import runpy
import unittest
from pathlib import Path

summary = runpy.run_path(str(Path(__file__).resolve().parents[1] / "build/worker-report.py"))["summary"]


class WorkerReport(unittest.TestCase):
    def test_session_boundaries(self):
        report = summary(["broken", "0 1 2048 0.1 1 2 0", "3600 1 4096 1.2 -1 3 1", "3700 2 1024 0 0 1 0"])
        self.assertIn("процессов 2 · без захвата 1", report)
        self.assertIn("изменение RSS +2.0", report)
        self.assertIn("Повторов 4 · ошибок отправки 1", report)
        self.assertEqual(summary([]), "Пока нет замеров")
