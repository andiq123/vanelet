#pragma once
#include <stdint.h>
#include <stdbool.h>

// Borrowed strings point to static storage. No ownership crosses the bridge.
typedef struct {
    int32_t speeds[2], targets[2], peak, cpu, gpu;
    const char *leader, *key, *missing;
    bool automatic, manual;
} Telemetry;

Telemetry sample_telemetry(double (*read_key)(const char *));

typedef struct {
    double previous, older, filtered, stable, rise;
    uint32_t cool_ticks;
    bool rising, max_cooling;
} CurveState;

double smart_curve_step(CurveState *state, double input, double minimum, double current);
