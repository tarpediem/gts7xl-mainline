"""Host test of the DisplayPort Alt Mode state machine of the MAX77705 driver.

Compiles linux/drivers/power/supply/max77705_dp_sm.h with gcc against a fake mailbox that
replays the replies recorded on the tablet (docs/usbc-dp-design.md, stages 0-2).
"""

import subprocess
from pathlib import Path

import pytest

HEADER = Path(__file__).resolve().parents[1] / "linux/drivers/power/supply/max77705_dp_sm.h"

HARNESS = r"""
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint8_t u8;
typedef uint32_t u32;
#define fallthrough __attribute__((__fallthrough__))
#include "max77705_dp_sm.h"

static u32 hdr[32], vdo[32];

static void le32(u8 *p, u32 v) { for (int i = 0; i < 4; i++) p[i] = v >> (8 * i); }

static int f_reply(void *ctx, u8 id, u8 *buf)
{
	memset(buf, 0, MAX77705_DP_REPLY_LEN);
	buf[0] = 0x4b;
	buf[1] = id;
	le32(buf + 4, hdr[id]);
	le32(buf + 8, vdo[id]);
	return 0;
}
static int f_enter(void *ctx) { puts("enter"); return 0; }
static int f_configure(void *ctx) { puts("configure"); return 0; }
static void f_apply(void *ctx, bool on) { printf("apply %d\n", on); }
static void f_hpd(void *ctx, bool high) { printf("hpd %d\n", high); }

static const struct max77705_dp_ops ops = {
	.reply = f_reply, .enter = f_enter, .configure = f_configure,
	.apply = f_apply, .hpd = f_hpd,
};

/* stdin: "set ID HDR VDO" | "poll VDM_INT PD_INT" | "reset" */
int main(void)
{
	struct max77705_dp_sm sm;
	char line[128], cmd[16];
	unsigned int a, b, c;

	max77705_dp_sm_init(&sm);
	while (fgets(line, sizeof(line), stdin)) {
		if (sscanf(line, "%15s %i %i %i", cmd, &a, &b, &c) < 1)
			continue;
		if (!strcmp(cmd, "set")) {
			hdr[a] = b;
			vdo[a] = c;
		} else if (!strcmp(cmd, "poll")) {
			puts("-");
			max77705_dp_sm_poll(&sm, a, b, &ops, NULL);
		} else if (!strcmp(cmd, "reset")) {
			puts("reset");
			max77705_dp_sm_reset(&sm, &ops, NULL);
		}
	}
	return 0;
}
"""

# recorded from the HDMI adapter
ADAPTER = """
set 2 0xff008042 0xff010000
set 3 0xff018043 0x00000405
set 4 0xff018144 0
set 0x10 0xff018150 0x0000000a
set 0x11 0xff018151 0
set 6 0xff018106 0x0000018a
"""


@pytest.fixture(scope="module")
def sm(tmp_path_factory):
    d = tmp_path_factory.mktemp("dpsm")
    (d / "harness.c").write_text(HARNESS)
    exe = d / "harness"
    subprocess.run(
        ["gcc", "-Wall", "-Werror", "-Wno-unused-parameter", "-I", str(HEADER.parent),
         "-o", str(exe), str(d / "harness.c")],
        check=True,
    )

    def run(script: str) -> list[list[str]]:
        out = subprocess.run([str(exe)], input=script, capture_output=True, text=True,
                             check=True, timeout=10).stdout.splitlines()
        steps: list[list[str]] = []
        for line in out:
            if line in ("-", "reset"):
                steps.append([] if line == "-" else ["reset"])
            else:
                steps[-1].append(line)
        return steps

    return run


def test_full_sequence_as_on_hardware(sm):
    steps = sm(ADAPTER + """
poll 0x07 0x00
poll 0x08 0x04
poll 0x00 0x18
poll 0x00 0x00
""")
    assert steps == [["enter"], ["configure"], ["apply 1", "hpd 1"], []]


def test_nothing_without_discovery(sm):
    assert sm(ADAPTER + "poll 0x00 0x00\npoll 0x01 0x00\n") == [[], []]


def test_discovery_bits_may_arrive_over_two_polls(sm):
    assert sm(ADAPTER + "poll 0x02 0\npoll 0x04 0\n") == [[], ["enter"]]


def test_no_displayport_svid_sends_nothing(sm):
    steps = sm(ADAPTER + "set 2 0xff008042 0x04e80000\npoll 0x07 0\npoll 0x07 0x1c\n")
    assert steps == [[], []]


def test_second_svid_of_a_vdo_counts(sm):
    assert sm(ADAPTER + "set 2 0xff008042 0x04e8ff01\npoll 0x07 0\n") == [["enter"]]


def test_stale_reply_with_zero_header_sends_nothing(sm):
    assert sm(ADAPTER + "set 2 0 0xff010000\npoll 0x07 0\n") == [[]]


def test_pin_assignment_d_only_is_refused(sm):
    assert sm(ADAPTER + "set 3 0xff018043 0x00000805\npoll 0x07 0\n") == [[]]


def test_receptacle_reports_pins_in_the_ufp_field(sm):
    assert sm(ADAPTER + "set 3 0xff018043 0x00040045\npoll 0x07 0\n") == [["enter"]]


def test_enter_mode_nak_stops(sm):
    steps = sm(ADAPTER + "set 4 0xff018184 0\npoll 0x07 0\npoll 0x08 0x04\npoll 0x08 0x1c\n")
    assert steps == [["enter"], [], []]


def test_enter_mode_timeout_stops(sm):
    polls = "poll 0 0\n" * 12
    steps = sm(ADAPTER + "poll 0x07 0\n" + polls + "poll 0x08 0x04\n")
    assert steps[0] == ["enter"]
    assert all(s == [] for s in steps[1:])


def test_waits_for_the_status_to_say_connected(sm):
    steps = sm(ADAPTER + """
set 0x10 0xff018150 0x00000008
poll 0x07 0
poll 0x08 0x04
poll 0 0
poll 0 0x10
""")
    assert steps == [["enter"], [], [], ["configure"]]


def test_configure_nak_never_switches_the_lanes(sm):
    steps = sm(ADAPTER + "set 0x11 0xff018191 0\npoll 0x07 0\npoll 0x08 0x04\npoll 0 0x18\npoll 0 0x10\n")
    assert steps == [["enter"], ["configure"], [], []]


def test_hpd_follows_attention_and_status(sm):
    steps = sm(ADAPTER + """
poll 0x07 0
poll 0x08 0x04
poll 0 0x08
set 6 0xff018106 0x0000018a
poll 0 0x10
set 6 0xff018106 0x0000000a
poll 0 0x10
set 0x10 0xff018150 0x0000008a
poll 0 0x04
""")
    assert steps[2] == ["apply 1"]
    assert steps[3:] == [["hpd 1"], ["hpd 0"], ["hpd 1"]]


def test_irq_hpd_with_hpd_high_does_not_notify_again(sm):
    """msm_dp takes a runtime PM reference per "connected" and drops one per unplug."""
    steps = sm(ADAPTER + "poll 0x07 0\npoll 0x08 0x04\npoll 0 0x18\npoll 0 0x10\n")
    assert steps[2] == ["apply 1", "hpd 1"]
    assert steps[3] == []


def test_reset_undoes_once_and_allows_a_new_attach(sm):
    steps = sm(ADAPTER + """
poll 0x07 0
poll 0x08 0x04
poll 0 0x18
reset
reset
poll 0 0
poll 0x07 0
""")
    assert steps[3:] == [["reset", "hpd 0", "apply 0"], ["reset"], [], ["enter"]]


def test_reset_before_the_lanes_moved_touches_nothing(sm):
    assert sm(ADAPTER + "poll 0x07 0\nreset\n") == [["enter"], ["reset"]]


def test_late_status_update_does_not_take_back_the_attention(sm):
    """A monitor that kept its power over a tablet reboot: HPD high comes before the
    answer to Enter Mode's status request, which still says low (seen on the tablet)."""
    steps = sm(ADAPTER + "poll 0x07 0\npoll 0x08 0x10\npoll 0 0x04\npoll 0 0x08\npoll 0 0\n")
    assert steps == [["enter"], ["configure"], [], ["apply 1", "hpd 1"], []]


def test_missed_attention_is_read_again(sm):
    """Lanes on, no HPD: look at the last Attention once more, a single time."""
    steps = sm(ADAPTER + "poll 0x07 0\npoll 0x08 0x04\npoll 0 0x08\n" + "poll 0 0\n" * 12)
    assert steps[2] == ["apply 1"]
    assert sum(steps[3:], []) == ["hpd 1"]


def test_unreadable_attention_is_tried_again(sm):
    steps = sm(ADAPTER + """
poll 0x07 0
poll 0x08 0x04
poll 0 0x08
set 6 0 0
poll 0 0x10
set 6 0xff018106 0x0000018a
poll 0 0
""")
    assert steps[3:] == [[], ["hpd 1"]]
