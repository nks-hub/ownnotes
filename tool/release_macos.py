"""Build, notarize and verify the OwnNotes macOS release ZIP."""

import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile


def run(*args, cwd=None, capture=False):
    return subprocess.run(args, cwd=cwd, capture_output=capture, text=True, check=True).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--flutter', default='flutter')
    parser.add_argument('--telemetry', required=True, type=Path)
    parser.add_argument('--team', required=True)
    parser.add_argument('--identity', required=True, help='Developer ID Application signing identity')
    parser.add_argument('--key', required=True, type=Path, help='App Store Connect API private key')
    parser.add_argument('--key-id', required=True)
    parser.add_argument('--issuer', required=True)
    args = parser.parse_args()
    mobile = Path(__file__).resolve().parents[1] / 'apps/mobile'
    output = mobile / 'build/macos-release'
    output.mkdir(exist_ok=True, parents=True)
    telemetry = args.telemetry.resolve(strict=True)
    run(args.flutter, 'pub', 'get', '--enforce-lockfile', cwd=mobile)
    run(args.flutter, 'build', 'macos', '--release', '--no-pub', '--config-only',
        f'--dart-define-from-file={telemetry}', cwd=mobile)

    with tempfile.TemporaryDirectory(dir=output) as temp:
        temp = Path(temp)
        archive = temp / 'OwnNotes.xcarchive'
        run('xcodebuild', '-workspace', 'macos/Runner.xcworkspace', '-scheme', 'Runner',
            '-configuration', 'Release', '-destination', 'generic/platform=macOS', '-archivePath', archive,
            '-derivedDataPath', temp / 'DerivedData', f'DEVELOPMENT_TEAM={args.team}',
            'CODE_SIGN_STYLE=Manual', f'CODE_SIGN_IDENTITY={args.identity}', 'ENABLE_HARDENED_RUNTIME=YES',
            'OTHER_CODE_SIGN_FLAGS=--timestamp', 'ONLY_ACTIVE_ARCH=NO', 'archive', cwd=mobile)
        app = archive / 'Products/Applications/OwnNotes.app'
        info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
        if info['CFBundleIdentifier'] != 'com.nkshub.nextcloudnotes':
            raise RuntimeError('Unexpected application bundle identifier')
        executable = app / 'Contents/MacOS' / info['CFBundleExecutable']
        architectures = set(run('lipo', '-archs', executable, capture=True).split())
        if architectures != {'arm64', 'x86_64'}:
            raise RuntimeError(f'The macOS release must be universal, found {sorted(architectures)}')
        run('codesign', '--verify', '--deep', '--strict', app)
        details = subprocess.run(['codesign', '-dv', '--verbose=4', app], capture_output=True,
                                 text=True, check=True).stderr.splitlines()
        if not any(line.startswith('Authority=Developer ID Application:') for line in details):
            raise RuntimeError('The archive does not carry a Developer ID Application signature')
        submission = temp / 'submission.zip'
        run('ditto', '-c', '-k', '--keepParent', app, submission)
        response = json.loads(run('xcrun', 'notarytool', 'submit', submission, '--key', args.key.resolve(),
                                  '--key-id', args.key_id, '--issuer', args.issuer, '--wait', '--output-format', 'json',
                                  capture=True))
        if response.get('status') != 'Accepted':
            raise RuntimeError(f"Notarization {response.get('id')}: {response.get('status')}")
        run('xcrun', 'stapler', 'staple', app)
        run('xcrun', 'stapler', 'validate', app)
        run('spctl', '--assess', '--type', 'execute', '--verbose=2', app)
        name = f"OwnNotes-{info['CFBundleShortVersionString']}-{info['CFBundleVersion']}-macOS-universal.zip"
        packaged = temp / name
        run('ditto', '-c', '-k', '--keepParent', app, packaged)
        os.replace(packaged, output / name)
        print(f"{output / name} (notarization {response['id']})")


if __name__ == '__main__':
    main()
