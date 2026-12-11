"""Run with the same Python dependencies as scripts/generate_types."""

import runpy
import unittest
from pathlib import Path
from unittest.mock import patch

from pydantic import confloat, conint


class ProtocolTypeTest(unittest.TestCase):
    def test_bounded_numbers_keep_their_lua_types(self):
        script = Path(__file__).resolve().parents[1] / "scripts" / "generate_types"
        generator = runpy.run_path(str(script))["DAPTypesGenerator"]
        # Test field conversion without downloading the protocol schema.
        with patch.object(generator, "create_module"):
            types = generator()
        self.assertEqual(types.type_name(conint(ge=1)), "integer")
        self.assertEqual(types.type_name(confloat(ge=0, le=100)), "number")
        self.assertEqual(types.type_name(bool), "boolean")


if __name__ == "__main__":
    unittest.main()
