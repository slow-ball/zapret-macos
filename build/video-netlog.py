"""Offline Chrome NetLog summary. Never print URLs, headers, IPs or arbitrary strings."""
import json
import sys
from urllib.parse import urlsplit


def summarize(data):
    types = {v: k for k, v in data["constants"]["logEventTypes"].items()}
    phases = data["constants"].get("logEventPhase", {})
    requests = {}
    for event in data["events"]:
        kind = types.get(event["type"])
        source = event["source"]["id"]
        params = event.get("params") or {}
        now = int(event["time"])
        if kind == "URL_REQUEST_START_JOB" and "url" in params:
            url = urlsplit(params.get("url", ""))
            host = url.hostname or ""
            if url.path != "/videoplayback" or not (host == "googlevideo.com" or host.endswith(".googlevideo.com")):
                requests.pop(source, None)
                continue
            requests[source] = {"start": now, "stage": "no_send_observed"}
        item = requests.get(source)
        if not item:
            continue
        if kind == "HTTP_TRANSACTION_SEND_REQUEST_HEADERS":
            item["stage"] = "send_headers"
        elif kind == "HTTP_TRANSACTION_READ_RESPONSE_HEADERS":
            item["stage"] = "response_headers"
        elif kind == "URL_REQUEST_JOB_BYTES_READ":
            item["stage"] = "body"
        code = params.get("net_error", 0)
        if type(code) is int and code < 0 and code != -1:
            item["error"] = code
        if kind == "REQUEST_ALIVE" and event.get("phase") == phases.get("PHASE_END", 2):
            requests.pop(source)
            if "error" in item:
                yield f'{now-item["start"]} ms · net_error={item["error"]} · {item["stage"]}'


if __name__ == "__main__":
    try:
        with open(sys.argv[1], encoding="utf-8") as file:
            lines = list(summarize(json.load(file)))
        print("\n".join(lines) or "Нет завершённых запросов видео с ошибками")
    except (OSError, ValueError, TypeError, IndexError, KeyError, AttributeError):
        sys.exit("Не удалось прочитать NetLog. Остановите запись в Chrome и проверьте файл.")
