import unittest
from fastdesk_platforms import select_matrix


class PlatformSelectionTests(unittest.TestCase):
    def test_windows_validation_only_schedules_one_windows_job(self):
        jobs = select_matrix("windows")["include"]
        self.assertEqual(len(jobs), 1)
        self.assertEqual(jobs[0]["platform"], "windows")
        self.assertEqual(jobs[0]["target"], "x86_64-pc-windows-msvc")

    def test_partial_build_cannot_publish_and_full_build_keeps_all_installers(self):
        with self.assertRaises(ValueError):
            select_matrix("windows", publish=True)
        jobs = select_matrix("all", publish=True)["include"]
        self.assertEqual(len(jobs), 5)
        self.assertEqual(sum(job["platform"] == "macos" for job in jobs), 2)


if __name__ == "__main__":
    unittest.main()
