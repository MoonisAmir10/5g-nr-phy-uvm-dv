import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

import gen_3gpp_vectors as gv  # noqa: E402


def test_24_mode_3gpp_equivalence():
    rows = gv.run_cross_validation()
    assert len(rows) == 24
    for r in rows:
        assert r["status"] == "PASS"
        assert r["clips"] == 0
        assert r["evm_pct"] < 0.5
        assert r["sqnr_db"] > 55.0


def test_dpi_config_validation_flags():
    lib = gv.load_dpi()
    assert lib.nr_dpi_validate_cfg(0, 0, 0, 0, 0, 1, 0, 8, 1, 0, 0, 0, 4, 1, 0) == 0   # (8+3)*8=88 <= 96 bits
    assert (lib.nr_dpi_validate_cfg(0, 3, 0, 0, 0, 1, 0, 8, 1, 0, 0, 0, 4, 1, 0) & 0x1) != 0  # ERR_FFT_SIZE
    assert (lib.nr_dpi_validate_cfg(0, 0, 0, 0, 0, 1, 0, 8, 1, 0, 0, 3, 2, 1, 0) & 0x2) != 0  # ERR_RB_BOUNDS
    assert (lib.nr_dpi_validate_cfg(0, 0, 0, 0, 0, 1, 0, 8, 1, 0, 0, 0, 4, 0, 0) & 0x4) != 0  # ERR_NUM_SYMS
    assert (lib.nr_dpi_validate_cfg(0, 0, 0, 0, 0, 1, 0, 16, 1, 0, 0, 0, 4, 1, 0) & 0x8) != 0  # ERR_TB_LEN (152 > 96)
