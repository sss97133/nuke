"""python3 scripts/card-art/detect_vehicle_frame_test.py — the pure geometry rules of detect-vehicle-frame.py."""
import importlib.util, os, unittest
spec = importlib.util.spec_from_file_location("dvf", os.path.join(os.path.dirname(__file__), "detect-vehicle-frame.py"))
dvf = importlib.util.module_from_spec(spec); spec.loader.exec_module(dvf)


class Judge(unittest.TestCase):
    def test_whole_vehicle_clear_of_edges(self):
        g = dvf.judge([(2, 0.9, 0.1, 0.3, 0.9, 0.8)], "front_3quarter_driver")
        self.assertEqual(g["shot_type"], "whole_vehicle")
        self.assertEqual(g["view_class"], "front_three_quarter")
        self.assertFalse(g["people_present"])
        self.assertEqual(g["bbox"]["class"], "car")

    def test_cut_by_an_edge_is_partial_and_filling_the_frame_is_detail(self):
        self.assertEqual(dvf.judge([(2, 0.9, 0.0, 0.3, 0.8, 0.8)], None)["shot_type"], "partial_vehicle")
        self.assertEqual(dvf.judge([(2, 0.9, 0.0, 0.0, 1.0, 0.95)], None)["shot_type"], "detail")

    def test_no_vehicle_and_unknown_view_are_stated_not_guessed(self):
        g = dvf.judge([], None)
        self.assertEqual((g["bbox"], g["shot_type"], g["view_class"]), (None, "no_vehicle", "unknown"))

    def test_a_person_marks_the_photo_and_a_speck_does_not(self):
        car = (2, 0.9, 0.1, 0.3, 0.9, 0.8)
        self.assertTrue(dvf.judge([car, (0, 0.5, 0.4, 0.4, 0.5, 0.7)], None)["people_present"])
        self.assertFalse(dvf.judge([car, (0, 0.5, 0.4, 0.4, 0.41, 0.41)], None)["people_present"])

    def test_update_only_fills_unmeasured_rows(self):
        sql = dvf.update_sql([dict(id="00000000-0000-0000-0000-000000000001", bbox=None, pixel_width=10, pixel_height=5,
                                   people_present=False, view_class="unknown", shot_type="no_vehicle")], "run-x")
        self.assertIn("vi.frame_read_at IS NULL AND vi.bbox IS NULL", sql)
        self.assertIn(dvf.READER, sql)


if __name__ == "__main__":
    unittest.main()
