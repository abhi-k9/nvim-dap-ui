"""Run with the same Python dependencies as scripts/generate_types."""

import os
import runpy
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import requests
from pydantic import confloat, conint

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "generate_types"
GENERATOR = runpy.run_path(str(SCRIPT))


class ProtocolTypeTest(unittest.TestCase):
    def test_rejects_modified_input_before_model_generation(self):
        with (
            TemporaryDirectory() as folder,
            patch("datamodel_code_generator.generate") as generate,
        ):
            schema = Path(folder) / "input.json"
            schema.write_bytes(b"{}")
            with (
                patch.dict(os.environ, {"DAPUI_PROTOCOL_PATH": str(schema)}),
                self.assertRaisesRegex(ValueError, "checksum"),
            ):
                GENERATOR["DAPTypesGenerator"]()
            generate.assert_not_called()

    @patch("requests.get")
    def test_checks_response_status_and_content(self, get):
        response = get.return_value
        response.raise_for_status.side_effect = requests.HTTPError()
        with self.assertRaises(requests.HTTPError):
            GENERATOR["read_schema"](None)
        get.assert_called_once_with(GENERATOR["SCHEMA_URL"], timeout=(5, 30))
        response.raise_for_status.side_effect = None
        response.content = b"{}"
        with self.assertRaisesRegex(ValueError, "checksum"):
            GENERATOR["read_schema"](None)

    def test_bounded_numbers_keep_their_lua_types(self):
        generator = GENERATOR["DAPTypesGenerator"]
        # Test field conversion without downloading the protocol schema.
        with patch.object(generator, "create_module"):
            types = generator()
        self.assertEqual(types.type_name(conint(ge=1)), "integer")
        self.assertEqual(types.type_name(confloat(ge=0, le=100)), "number")
        self.assertEqual(types.type_name(bool), "boolean")


if __name__ == "__main__":
    unittest.main()
