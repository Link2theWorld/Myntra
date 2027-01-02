"""One clock for every process of a run."""

import sys
import time

if sys.platform == "darwin":

    def now():
        """What the screen stamps its frames with."""
        return time.clock_gettime(time.CLOCK_UPTIME_RAW)

elif sys.platform == "win32":
    now = time.perf_counter
else:
    now = time.monotonic
