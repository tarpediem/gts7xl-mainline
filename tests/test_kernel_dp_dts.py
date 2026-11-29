# tests/test_kernel_dp_dts.py
"""USB-C DisplayPort, stage 1 (docs/usbc-dp-design.md): the DT chain DPU -> DP -> QMP combo
PHY -> connector must be complete (a missing end defers the whole display), with the stock
voltages."""
import re
from pathlib import Path

import pytest

DTS = Path(__file__).parent.parent / "linux/arch/arm64/boot/dts/qcom/sm8250-samsung-gts7xl.dts"
pytestmark = pytest.mark.skipif(not DTS.exists(), reason="needs the linux/ checkout")


def block(src, head):
    m = re.search(r"\n(\t*)" + re.escape(head) + r" \{\n.*?\n\1\};", src, re.S)
    assert m, head
    return m.group(0)


def test_l18a_is_the_stock_912mv():
    reg = block(DTS.read_text(), "vreg_l18a_0p912: ldo18")
    assert "regulator-min-microvolt = <912000>;" in reg
    assert "regulator-max-microvolt = <912000>;" in reg


def test_combo_phy_supplies():
    phy = block(DTS.read_text(), "&usb_1_qmpphy")
    assert 'status = "okay";' in phy and "mode-switch;" in phy
    assert "vdda-phy-supply = <&vreg_l18a_0p912>;" in phy
    assert "vdda-pll-supply = <&vreg_l9a_1p2>;" in phy


def test_display_chain_is_complete():
    src = DTS.read_text()
    assert 'status = "okay";' in block(src, "&mdss_dp")
    assert "remote-endpoint = <&usb_1_qmpphy_dp_in>;" in block(src, "&mdss_dp_out")
    assert "remote-endpoint = <&mdss_dp_out>;" in block(src, "&usb_1_qmpphy_dp_in")
    assert "remote-endpoint = <&usbc_dp_con_in>;" in block(src, "&usb_1_qmpphy_out")
    con = block(src, "usbc-dp-connector")
    assert 'compatible = "dp-connector";' in con
    assert "remote-endpoint = <&usb_1_qmpphy_out>;" in con


def test_usb2_path_unchanged():
    dwc3 = block(DTS.read_text(), "&usb_1_dwc3")
    assert 'maximum-speed = "high-speed";' in dwc3 and "phys = <&usb_1_hsphy>;" in dwc3
