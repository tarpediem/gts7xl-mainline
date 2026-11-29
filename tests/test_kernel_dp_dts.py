# tests/test_kernel_dp_dts.py
"""USB-C DisplayPort (docs/usbc-dp-design.md): the DT chain DPU -> DP -> QMP combo
PHY -> redriver -> connector must be complete (a missing end defers the whole display), with the stock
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
    """DPU -> DP -> QMP combo PHY -> redriver -> connector, both directions of every link."""
    src = DTS.read_text()
    assert 'status = "okay";' in block(src, "&mdss_dp")
    assert "remote-endpoint = <&usb_1_qmpphy_dp_in>;" in block(src, "&mdss_dp_out")
    assert "remote-endpoint = <&mdss_dp_out>;" in block(src, "&usb_1_qmpphy_dp_in")
    assert "remote-endpoint = <&ps5169_in>;" in block(src, "&usb_1_qmpphy_out")
    assert "remote-endpoint = <&usb_1_qmpphy_out>;" in block(src, "ps5169_in: endpoint")
    assert "remote-endpoint = <&usbc_con_ss>;" in block(src, "ps5169_out: endpoint")
    assert "remote-endpoint = <&ps5169_out>;" in block(src, "usbc_con_ss: endpoint")
    assert 'compatible = "usb-c-connector";' in block(src, "connector")
    assert "usbc-dp-connector" not in src


def test_redriver_and_aux_switch_use_the_stock_gpios():
    src = DTS.read_text()
    redriver = block(src, "typec-mux@28")
    assert 'compatible = "parade,ps5169";' in redriver
    assert "enable-gpios = <&tlmm 8 GPIO_ACTIVE_HIGH>;" in redriver
    sbu = block(src, "usb-sbu-mux")
    assert 'compatible = "gpio-sbu-mux";' in sbu
    assert "enable-gpios = <&tlmm 10 GPIO_ACTIVE_LOW>;" in sbu
    assert "select-gpios = <&tlmm 47 GPIO_ACTIVE_HIGH>;" in sbu
    assert "remote-endpoint = <&usb_sbu_mux_in>;" in block(src, "usbc_con_sbu: endpoint")


def test_usb2_path_unchanged():
    dwc3 = block(DTS.read_text(), "&usb_1_dwc3")
    assert 'maximum-speed = "high-speed";' in dwc3 and "phys = <&usb_1_hsphy>;" in dwc3
