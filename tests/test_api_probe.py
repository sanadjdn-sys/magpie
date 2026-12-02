"""Runs tools/api_probe.py against canned responses. No network needed.

Run with: python3 tests/test_api_probe.py
"""
import importlib.util
import io
import json
import os
import pathlib
import tempfile
import urllib.error

ROOT = pathlib.Path(__file__).resolve().parent.parent

RESPONSES = {
    "/data/wow/ruleset/index": {"rulesets": [
        {"id": 1, "name": {"en_GB": "PvP"}}, {"id": 2, "name": {"en_GB": "Normal"}}]},
    "/data/wow/ruleset/2/auctions/": {"auctions": [
        {"id": 110, "name": {"en_GB": "Orgrimmar"}}, {"id": 111, "name": "Booty Bay"}]},
    "/data/wow/ruleset/2/auctions/110": {"auctions": [
        {"id": 1, "item": {"id": 2589}, "buyout": 500, "quantity": 1, "time_left": "LONG"},
        {"id": 2, "item": {"id": 2589}, "buyout": 450, "quantity": 1, "time_left": "SHORT"},
        {"id": 3, "item": {"id": 774}, "buyout": 90, "quantity": 1, "time_left": "LONG"}]},
    "/data/wow/ruleset/2/auctions/110/commodities": {"auctions": [
        {"id": 9, "item": {"id": 2447}, "unit_price": 12, "quantity": 40}]},
    "/data/wow/item/19019": {"id": 19019},
}


class FakeResponse(io.BytesIO):
    status = 200
    headers = {"Last-Modified": "Wed, 02 Dec 2026 19:23:00 GMT"}

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


def fake_urlopen(request, timeout=None):
    url = request.full_url
    if "oauth.battle.net" in url:
        return FakeResponse(json.dumps({"access_token": "t"}).encode())
    path = url.split("api.blizzard.com", 1)[1].split("?", 1)[0]
    if path in RESPONSES:
        return FakeResponse(json.dumps(RESPONSES[path]).encode())
    raise urllib.error.HTTPError(url, 404, "Not Found", {}, io.BytesIO(b'{"code":404}'))


def main():
    os.environ.update(BNET_CLIENT_ID="id", BNET_CLIENT_SECRET="secret",
                      BNET_REGION="eu", MAGPIE_RULESET="Normal")
    spec = importlib.util.spec_from_file_location("api_probe", ROOT / "tools" / "api_probe.py")
    probe = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(probe)
    probe.urllib.request.urlopen = fake_urlopen

    with tempfile.TemporaryDirectory() as folder:
        os.chdir(folder)
        assert probe.main() == 0
        report = json.load(open("api-probe-report.json"))

    assert report["chosen_ruleset"] == {"id": 2, "name": "Normal"}
    assert [h["id"] for h in report["houses"]] == [110, 111]
    first = report["listings"][0]
    assert first["items"]["rows"] == 3 and first["items"]["distinct_items"] == 2
    assert first["commodities"]["rows"] == 1
    assert report["listings"][1]["items"] == {"status": 404}
    text = "\n".join(probe.lines)
    assert "auction data is available" in text
    assert "secret" not in text and '"t"' not in text
    print("api probe: all checks passed")


if __name__ == "__main__":
    main()
