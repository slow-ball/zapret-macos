from pathlib import Path
import runpy
import unittest

summarize = runpy.run_path(str(Path(__file__).resolve().parents[1] / "build/video-netlog.py"))["summarize"]


class VideoNetLog(unittest.TestCase):
    def test_stages_and_privacy(self):
        names = ["URL_REQUEST_START_JOB", "HTTP_TRANSACTION_SEND_REQUEST_HEADERS",
                 "HTTP_TRANSACTION_READ_RESPONSE_HEADERS", "REQUEST_ALIVE"]
        events = []
        for source, host in enumerate(["googlevideo.com", "rr.googlevideo.com", "othergooglevideo.com"]):
            def add(kind, t, **params):
                events.append(dict(type=kind, source=dict(id=source), time=str(t), params=params, phase=2))
            add(0, 100, url=f"https://{host}/videoplayback?secret=private")
            if source:
                add(1, 200, headers=["private"])
            add(0, 4969, net_error=-7)
            add(3, 4970, net_error=-7)
        data = dict(constants=dict(logEventTypes=dict(zip(names, range(4)))), events=events)
        self.assertEqual(list(summarize(data)), ["4870 ms · net_error=-7 · no_send_observed",
                                                "4870 ms · net_error=-7 · send_headers"])
