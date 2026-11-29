"""Build, notarize and verify the OwnNotes macOS release ZIP."""

import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
from urllib.parse import quote
from xml.etree import ElementTree


def run(*args, cwd=None, capture=False):
    return subprocess.run(args, cwd=cwd, capture_output=capture, text=True, check=True).stdout


def sign_updater(app, identity):
    framework = app / 'Contents/Frameworks/Sparkle.framework/Versions/B'
    signing = ['codesign', '--force', '--options', 'runtime', '--timestamp', '--sign', identity]
    entitlements = run('codesign', '-d', '--entitlements', '-', '--xml', app, capture=True)
    rights = plistlib.loads(entitlements.encode())
    names = rights.get('com.apple.security.temporary-exception.mach-lookup.global-name', [])
    bundle_id = plistlib.loads((app / 'Contents/Info.plist').read_bytes())['CFBundleIdentifier']
    if not rights.get('com.apple.security.app-sandbox') or not all(
            f'{bundle_id}-{suffix}' in names for suffix in ['spks', 'spki']):
        raise RuntimeError('Missing sandbox installer entitlements')
    for relative in ['XPCServices/Installer.xpc', 'XPCServices/Downloader.xpc', 'Autoupdate', 'Updater.app']:
        bundle = framework / relative
        metadata = ['--preserve-metadata=entitlements'] if relative.endswith('Downloader.xpc') else []
        run(*signing, *metadata, bundle)
    run(*signing, framework)
    run(*signing, '--preserve-metadata=entitlements', app)


def make_appcast(mobile, archive, info, key_file):
    tools = mobile / 'macos/Pods/Sparkle/bin'
    key = ['--ed-key-file', key_file] if key_file else ['--account', 'com.nkshub.nextcloudnotes']
    tag = f"v{info['CFBundleShortVersionString']}+{info['CFBundleVersion']}"
    prefix = f'https://github.com/nks-hub/ownnotes/releases/download/{quote(tag, safe="")}/'
    feed = archive.with_name('appcast.xml')
    run(tools / 'generate_appcast', *key, '--maximum-deltas', '0', '--download-url-prefix', prefix,
        '-o', feed, archive.parent)
    run(tools / 'sign_update', *key, '--verify', feed)
    namespace = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
    items = ElementTree.parse(feed).findall('./channel/item')
    item = next((i for i in items if i.findtext(namespace + 'version') == info['CFBundleVersion']), None)
    if item is None:
        raise RuntimeError('Missing build in the generated appcast')
    enclosure = item.find('enclosure')
    if (enclosure is None or enclosure.get('url') != prefix + archive.name
            or int(enclosure.get('length', '0')) != archive.stat().st_size):
        raise RuntimeError('The signed feed does not describe this archive')
    signature = enclosure.attrib[namespace + 'edSignature']
    run(tools / 'sign_update', *key, '--verify', archive, signature)
    # Check against the key embedded in the application that receives the update.
    verify = """import Foundation
import CryptoKit
let args = CommandLine.arguments
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: args[1])!)
let bytes = try Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe)
guard key.isValidSignature(Data(base64Encoded: args[2])!, for: bytes) else { exit(1) }
"""
    subprocess.run(['swift', '-', info['SUPublicEDKey'], signature, archive], input=verify, text=True, check=True)
    return feed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--flutter', default='flutter')
    parser.add_argument('--telemetry', required=True, type=Path)
    parser.add_argument('--team', required=True)
    parser.add_argument('--identity', required=True, help='Developer ID Application signing identity')
    parser.add_argument('--key', required=True, type=Path, help='App Store Connect API private key')
    parser.add_argument('--key-id', required=True)
    parser.add_argument('--issuer', required=True)
    parser.add_argument('--sparkle-key-file', type=Path, help='Optional exported OwnNotes Sparkle key; defaults to the dedicated keychain account')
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
        sign_updater(app, args.identity)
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
        group = temp / 'distribution'
        group.mkdir()
        packaged = group / name
        run('ditto', '-c', '-k', '--keepParent', app, packaged)
        feed = make_appcast(mobile, packaged, info, args.sparkle_key_file)
        os.replace(packaged, output / name)
        os.replace(feed, output / feed.name)
        print(f"{output / name} (notarization {response['id']})")


if __name__ == '__main__':
    main()
