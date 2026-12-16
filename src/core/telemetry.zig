const std = @import("std");

/// Lock-free-friendly Raw Input mouse telemetry analyzer.
/// Tracks real-time polling rate (Hz), inter-packet jitter (ms),
/// rolling oscilloscope history, and click-chatter / double-click diagnostics.
pub const TelemetryAnalyzer = struct {
    pub const HISTORY_LEN = 128;

    // Inter-packet intervals in microseconds (rolling ring)
    deltas_us: [HISTORY_LEN]f32 = @splat(0),
    hz_history: [HISTORY_LEN]f32 = @splat(0),
    write_idx: usize = 0,
    sample_count: usize = 0,

    last_move_us: ?u64 = null,
    total_packets: u64 = 0,
    peak_hz: f32 = 0.0,
    current_hz: f32 = 0.0,
    avg_interval_ms: f32 = 0.0,
    jitter_ms: f32 = 0.0,

    // Click diagnostics (left & right buttons)
    last_left_down_us: ?u64 = null,
    last_right_down_us: ?u64 = null,
    last_left_interval_ms: f32 = 0.0,
    last_right_interval_ms: f32 = 0.0,
    left_clicks: u64 = 0,
    right_clicks: u64 = 0,
    left_chatter_alerts: u32 = 0, // < 30ms between consecutive presses
    right_chatter_alerts: u32 = 0,

    pub const CHATTER_THRESHOLD_MS: f32 = 30.0;

    pub fn reset(self: *TelemetryAnalyzer) void {
        self.* = .{};
    }

    /// Records a WM_INPUT mouse motion sample timestamped in microseconds (QPC).
    pub fn recordMotionSample(self: *TelemetryAnalyzer, timestamp_us: u64) void {
        self.total_packets += 1;
        if (self.last_move_us) |prev| {
            if (timestamp_us > prev) {
                const dt_us = timestamp_us - prev;
                // Ignore long idle gaps (> 120ms) so resting the mouse doesn't corrupt jitter stats
                if (dt_us >= 50 and dt_us <= 120_000) {
                    const dt_f: f32 = @floatFromInt(dt_us);
                    const inst_hz = 1_000_000.0 / dt_f;
                    self.deltas_us[self.write_idx] = dt_f;
                    self.hz_history[self.write_idx] = inst_hz;
                    self.write_idx = (self.write_idx + 1) % HISTORY_LEN;
                    if (self.sample_count < HISTORY_LEN) self.sample_count += 1;
                    self.recomputeStats();
                }
            }
        }
        self.last_move_us = timestamp_us;
    }

    pub fn recordButtonDown(self: *TelemetryAnalyzer, is_left: bool, timestamp_us: u64) void {
        if (is_left) {
            self.left_clicks += 1;
            if (self.last_left_down_us) |prev| {
                if (timestamp_us > prev) {
                    const dt_ms = @as(f32, @floatFromInt(timestamp_us - prev)) / 1000.0;
                    self.last_left_interval_ms = dt_ms;
                    if (dt_ms < CHATTER_THRESHOLD_MS) self.left_chatter_alerts += 1;
                }
            }
            self.last_left_down_us = timestamp_us;
        } else {
            self.right_clicks += 1;
            if (self.last_right_down_us) |prev| {
                if (timestamp_us > prev) {
                    const dt_ms = @as(f32, @floatFromInt(timestamp_us - prev)) / 1000.0;
                    self.last_right_interval_ms = dt_ms;
                    if (dt_ms < CHATTER_THRESHOLD_MS) self.right_chatter_alerts += 1;
                }
            }
            self.last_right_down_us = timestamp_us;
        }
    }

    fn recomputeStats(self: *TelemetryAnalyzer) void {
        if (self.sample_count == 0) return;
        var sum_us: f64 = 0.0;
        for (0..self.sample_count) |i| {
            sum_us += self.deltas_us[i];
        }
        const mean_us = sum_us / @as(f64, @floatFromInt(self.sample_count));
        var var_sum: f64 = 0.0;
        for (0..self.sample_count) |i| {
            const diff = @as(f64, self.deltas_us[i]) - mean_us;
            var_sum += diff * diff;
        }
        const std_us = @sqrt(var_sum / @as(f64, @floatFromInt(self.sample_count)));

        self.avg_interval_ms = @floatCast(mean_us / 1000.0);
        self.jitter_ms = @floatCast(std_us / 1000.0);
        self.current_hz = if (mean_us > 0.0) @floatCast(1_000_000.0 / mean_us) else 0.0;
        if (self.current_hz > self.peak_hz and self.sample_count >= 12) {
            self.peak_hz = self.current_hz;
        }
    }

    /// Reads oscilloscope Hz sample chronologically (0 = oldest, sample_count-1 = newest).
    pub fn historyHzAt(self: *const TelemetryAnalyzer, chronological_idx: usize) f32 {
        if (self.sample_count == 0 or chronological_idx >= self.sample_count) return 0.0;
        if (self.sample_count < HISTORY_LEN) {
            return self.hz_history[chronological_idx];
        }
        return self.hz_history[(self.write_idx + chronological_idx) % HISTORY_LEN];
    }
};

// =============================================================================
// Unit Tests
// =============================================================================

test "TelemetryAnalyzer measures steady 1000Hz stream with zero jitter" {
    var t = TelemetryAnalyzer{};
    var ts: u64 = 10_000;
    for (0..40) |_| {
        t.recordMotionSample(ts);
        ts += 1000; // exact 1.000 ms interval => 1000 Hz
    }
    try std.testing.expectApproxEqAbs(@as(f32, 1000.0), t.current_hz, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), t.avg_interval_ms, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), t.jitter_ms, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 1000.0), t.peak_hz, 0.5);
}

test "TelemetryAnalyzer detects rapid double-click switch chatter" {
    var t = TelemetryAnalyzer{};
    t.recordButtonDown(true, 100_000);
    t.recordButtonDown(true, 350_000); // 250ms normal click
    try std.testing.expectEqual(@as(u32, 0), t.left_chatter_alerts);

    t.recordButtonDown(true, 365_000); // 15ms bounce => chatter alert!
    try std.testing.expectEqual(@as(u32, 1), t.left_chatter_alerts);
    try std.testing.expectApproxEqAbs(@as(f32, 15.0), t.last_left_interval_ms, 0.05);
}
