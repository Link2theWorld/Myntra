"""Medians, spreads and the noise between two groups of one version."""

import statistics


def median(values):
    return statistics.median(values) if values else None


def percentile(values, share):
    if not values:
        return None
    ordered = sorted(values)
    at = (len(ordered) - 1) * share
    low = int(at)
    high = min(low + 1, len(ordered) - 1)
    return ordered[low] + (ordered[high] - ordered[low]) * (at - low)


def apart(first, second):
    """How far the medians of two groups are apart, as a share of the first."""
    a, b = median(first), median(second)
    return abs(a - b) / a if a else None


def verdict(old, new, noise):
    """Slower counts only past 5% and past twice the noise."""
    a, b = median(old), median(new)
    if not a or b is None:
        return None
    change = b / a - 1
    if noise is None:
        return change, "unknown"
    if change > 0.05 and change > 2 * noise:
        return change, "slower"
    if change < -0.05 and -change > 2 * noise:
        return change, "faster"
    return change, "same"
