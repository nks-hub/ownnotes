"""Second participant in the opt-in Nextcloud Text integration test."""

import json
import os
import sys
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright


def reply(value):
    print(json.dumps(value), flush=True)


def run_commands(page, editor):
    editor.wait_for(timeout=45000)
    reply({"ready": True})
    for line in sys.stdin:
        cmd = json.loads(line)
        if cmd["action"] == "append":
            paragraph = editor.get_by_text(cmd["paragraph"], exact=True)
            paragraph.click()
            page.keyboard.press("End")
            page.keyboard.insert_text(cmd["text"])
            reply({"appended": True})
        elif cmd["action"] == "wait":
            editor.get_by_text(cmd["text"], exact=False).first.wait_for(timeout=45000)
            reply({"observed": True})
        elif cmd["action"] == "close":
            return
        else:
            raise ValueError("Unknown web test action")


def close_editor(page, note_id):
    # The mobile close callback can fire before Text's async teardown finishes.
    with page.expect_response(
        lambda res: res.request.method == "POST"
        and urlsplit(res.url).path.endswith(f"/session/{note_id}/close"),
        timeout=20000,
    ) as closing:
        page.locator("button.icon-close").click(timeout=6000)
    assert closing.value.ok, f"Text close HTTP {closing.value.status}"
    page.wait_for_function("() => window.peerClosed === true", timeout=10000)


def run():
    base = os.environ["OWNNOTES_LIVE_URL"].rstrip("/")
    note_id = int(sys.argv[1])
    with sync_playwright() as pw:
        api = pw.request.new_context(
            http_credentials={
                "username": os.environ["OWNNOTES_LIVE_USER2"],
                "password": os.environ["OWNNOTES_LIVE_PASSWORD2"],
                "origin": f"{urlsplit(base).scheme}://{urlsplit(base).netloc}",
                "send": "always",
            },
            extra_http_headers={"OCS-APIRequest": "true", "Accept": "application/json"},
        )
        response = api.post(
            base + "/ocs/v2.php/apps/files/api/v1/directEditing/open?format=json",
            form={"fileId": str(note_id), "path": "", "editorId": "text"},
        )
        assert response.ok, f"Direct editing HTTP {response.status}"
        address = response.json()["ocs"]["data"]["url"]
        assert urlsplit(address)[:2] == urlsplit(base)[:2]
        api.dispose()
        browser = pw.chromium.launch(channel=os.environ.get("OWNNOTES_BROWSER_CHANNEL"))
        try:
            page = browser.new_page()
            page.add_init_script(
                "window.DirectEditingMobileInterface = { close() { window.peerClosed = true } }"
            )
            try:
                page.goto(address, wait_until="domcontentloaded")
                run_commands(page, page.locator('.ProseMirror[contenteditable="true"]'))
            finally:
                close_editor(page, note_id)
            reply({"closed": True})
        finally:
            browser.close()


if __name__ == "__main__":
    try:
        run()
    except Exception as error:
        # A browser exception can contain the single-use editor URL.
        reply({"error": type(error).__name__})
        sys.exit(1)
