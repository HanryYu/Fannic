#ifndef FANLINE_SMC_H
#define FANLINE_SMC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define FANLINE_SMC_MAX_FANS 16

typedef struct FanlineSMCHandle FanlineSMCHandle;

typedef struct {
    int32_t id;
    double actual_rpm;
    double min_rpm;
    double max_rpm;
    double target_rpm;
    uint8_t mode;
    uint8_t mode_valid;
    uint8_t target_valid;
} FanlineSMCFan;

typedef struct {
    uint32_t fan_count;
    FanlineSMCFan fans[FANLINE_SMC_MAX_FANS];
    double temperature;
    double cpu_temperature;
    double gpu_temperature;
    uint8_t has_temperature;
    uint8_t has_cpu_temperature;
    uint8_t has_gpu_temperature;
    uint8_t has_soc_die_temperature;
    uint8_t mode_valid;
    uint8_t mode;
} FanlineSMCSnapshot;

/// Opens the AppleSMC user client. FanlineHardware uses the handle for reads;
/// only the privileged helper calls the write functions below.
int32_t fanline_smc_open(FanlineSMCHandle **out_handle);

void fanline_smc_close(FanlineSMCHandle *handle);

/// Reads fan tachometers, controller limits, mode, and the built-in CPU/GPU
/// thermal aggregate.  The aggregate is the maximum valid CPU/GPU source.
int32_t fanline_smc_snapshot(FanlineSMCHandle *handle, FanlineSMCSnapshot *out_snapshot);

/// Copies one fan entry without exposing the C fixed-size array layout to
/// Swift's importer.
int32_t fanline_smc_snapshot_get_fan(const FanlineSMCSnapshot *snapshot,
                                     uint32_t index,
                                     FanlineSMCFan *out_fan);

/* Write operations are intentionally separate from the Swift reader API and
 * are used only by the privileged helper target. The unprivileged app does
 * not link this target directly. */
int32_t fanline_smc_set_automatic(FanlineSMCHandle *handle);
int32_t fanline_smc_set_speed(FanlineSMCHandle *handle, uint32_t fan_id, double rpm);

/// Enables or disables the Apple Silicon thermal-manager handoff. This is an
/// Apple Silicon-only operation; non-arm64 callers receive unsupported
/// control. An explicit key-info response that Ftst does not exist makes
/// this a no-op; other read/write errors remain failures. The helper must
/// verify per-fan mode and target independently and release an available
/// handoff before returning to system automatic.
int32_t fanline_smc_set_firmware_handoff(FanlineSMCHandle *handle, uint8_t enabled);

const char *fanline_smc_error_string(int32_t code);

#ifdef __cplusplus
}
#endif

#endif /* FANLINE_SMC_H */
