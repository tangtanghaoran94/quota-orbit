import unittest

from antigravity_quota import quota_items


def response(buckets):
    group = {"name": "Gemini Models", "description": "Models within this group: A, B",
             "buckets": buckets}
    return {"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [group]}}}


class AntigravityQuotaTests(unittest.TestCase):
    def test_two_group_widget_order(self):
        payload = response([{"window": "weekly"}, {"window": "daily"}, {"window": "5h"}])
        payload["command"]["data"]["groups"].append({
            "name": "Claude and GPT models", "buckets": [
                {"window": "monthly"}, {"window": "5h"}, {"window": "weekly"}],
        })
        self.assertEqual([x["id"] for x in quota_items(payload)], [
            "Gemini Models/5h", "Claude and GPT models/5h",
            "Gemini Models/weekly", "Claude and GPT models/weekly",
            "Gemini Models/daily", "Claude and GPT models/monthly",
        ])

    def test_actual_bucket_structure_and_order(self):
        result = quota_items(response([
            {"id": "weekly", "window": "weekly", "remaining_fraction": 0},
            {"id": "short", "window": "5h", "remaining_fraction": .519,
             "reset_time": "2026-11-28T00:00:00Z"},
        ]))
        self.assertEqual([x["percent"] for x in result], [51.9, 0])
        self.assertEqual(result[0]["resetAt"], 1795824000)
        self.assertEqual(result[0]["label"], "Gemini · 5 小时")
        self.assertIn("A, B", result[0]["detail"])

    def test_unavailable_and_amount_only(self):
        result = quota_items(response([
            {"id": "1", "window": "1", "remaining_fraction": 0, "disabled": True},
            {"id": "2", "window": "2", "remaining_fraction": None, "remaining_amount": 7},
            {"id": "3", "window": "3", "remaining_fraction": 1.2},
        ]))
        self.assertEqual([x["percent"] for x in result], [None, None, None])
        self.assertIn("7", result[1]["detail"])
        self.assertIsNone(result[0]["resetAt"])

    def test_model_or_error_responses_are_not_quota(self):
        self.assertEqual(quota_items({"status": "SUCCESS", "response": "100%"}), [])
        payload = response([])
        payload["status"] = "ERROR"
        self.assertEqual(quota_items(payload), [])


if __name__ == "__main__":
    unittest.main()
