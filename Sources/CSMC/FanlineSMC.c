#include "FanlineSMC.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

/*
 * AppleSMC's request structure is private.  These offsets match the public
 * IOKit transport used by existing SMC clients, while keeping the bridge's
 * memory representation explicit instead of depending on Swift or C struct
 * padding. Read operations are used by FanlineHardware; write operations are
 * reachable only from the privileged helper target.
 */
enum {
    SMC_CALL_SELECTOR = 2,
    SMC_READ_BYTES = 5,
    SMC_READ_INDEX = 8,
    SMC_READ_KEY_INFO = 9,
    SMC_PACKET_SIZE = 80,
    SMC_KEY_OFFSET = 0,
    SMC_KEY_INFO_SIZE_OFFSET = 28,
    SMC_KEY_INFO_TYPE_OFFSET = 32,
    SMC_COMMAND_OFFSET = 42,
    SMC_INDEX_OFFSET = 44,
    SMC_RESULT_OFFSET = 40,
    SMC_BYTES_OFFSET = 48
};

enum {
    FANLINE_SMC_OK = 0,
    FANLINE_SMC_INVALID_ARGUMENT = -1,
    FANLINE_SMC_SERVICE_UNAVAILABLE = -2,
    FANLINE_SMC_OPEN_FAILED = -3,
    FANLINE_SMC_TRANSPORT_FAILED = -4,
    FANLINE_SMC_KEY_UNAVAILABLE = -5,
    FANLINE_SMC_NO_FANS = -6,
    FANLINE_SMC_INVALID_READING = -7,
    FANLINE_SMC_UNSUPPORTED_CONTROL = -8,
    FANLINE_SMC_KEY_NOT_FOUND = -9
};

struct FanlineSMCHandle {
    io_connect_t connection;
    pthread_mutex_t lock;
    int mode_key_lower;
    int firmware_handoff_seen;
};

/* The following HID event entry points are exported by IOKit but are not
 * declared by the SDK's public hidsystem headers.  They are used only for the
 * read-only Apple Silicon temperature path, as in other sensor readers. */
typedef struct __IOHIDEvent *FanlineIOHIDEventRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
extern FanlineIOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service,
                                                        int64_t type,
                                                        int32_t options,
                                                        int64_t time);
extern double IOHIDEventGetFloatValue(FanlineIOHIDEventRef event, int32_t field);

enum {
    FANLINE_HID_TEMPERATURE_EVENT = 15,
    FANLINE_HID_APPLE_VENDOR_PAGE = 0xff00,
    FANLINE_HID_TEMPERATURE_USAGE = 0x0005
};

static uint32_t fourcc(const char key[4]) {
    return ((uint32_t)(uint8_t)key[0] << 24) |
           ((uint32_t)(uint8_t)key[1] << 16) |
           ((uint32_t)(uint8_t)key[2] << 8) |
           (uint32_t)(uint8_t)key[3];
}

static void put_native_u32(uint8_t *bytes, size_t offset, uint32_t value) {
    memcpy(bytes + offset, &value, sizeof(value));
}

static uint32_t get_native_u32(const uint8_t *bytes, size_t offset) {
    uint32_t value = 0;
    memcpy(&value, bytes + offset, sizeof(value));
    return value;
}

static void put_key(uint8_t *bytes, const char key[4]) {
    put_native_u32(bytes, SMC_KEY_OFFSET, fourcc(key));
}

static void key_from_u32(uint32_t value, char out_key[5]) {
    out_key[0] = (char)((value >> 24) & 0xff);
    out_key[1] = (char)((value >> 16) & 0xff);
    out_key[2] = (char)((value >> 8) & 0xff);
    out_key[3] = (char)(value & 0xff);
    out_key[4] = '\0';
}

static void type_from_u32(uint32_t value, char out_type[5]) {
    key_from_u32(value, out_type);
}

static int smc_call(FanlineSMCHandle *handle,
                    const uint8_t input[SMC_PACKET_SIZE],
                    uint8_t output[SMC_PACKET_SIZE]) {
    if (handle == NULL || input == NULL || output == NULL) {
        return FANLINE_SMC_INVALID_ARGUMENT;
    }
    size_t output_size = SMC_PACKET_SIZE;
    kern_return_t result = IOConnectCallStructMethod(handle->connection,
                                                     SMC_CALL_SELECTOR,
                                                     input,
                                                     SMC_PACKET_SIZE,
                                                     output,
                                                     &output_size);
    if (result != KERN_SUCCESS || output_size < SMC_PACKET_SIZE) {
        return FANLINE_SMC_TRANSPORT_FAILED;
    }
    return FANLINE_SMC_OK;
}

static int smc_read(FanlineSMCHandle *handle,
                    const char key[4],
                    uint8_t out_bytes[32],
                    uint32_t *out_size,
                    char out_type[5]) {
    if (handle == NULL || key == NULL || out_bytes == NULL ||
        out_size == NULL || out_type == NULL) {
        return FANLINE_SMC_INVALID_ARGUMENT;
    }
    uint8_t input[SMC_PACKET_SIZE] = {0};
    uint8_t output[SMC_PACKET_SIZE] = {0};
    put_key(input, key);
    input[SMC_COMMAND_OFFSET] = SMC_READ_KEY_INFO;
    if (smc_call(handle, input, output) != FANLINE_SMC_OK) {
        return FANLINE_SMC_TRANSPORT_FAILED;
    }
    /* SmcNotFound is a capability result only at the key-info stage.
     * A failure after a key was found must not be treated as absence. */
    if (output[SMC_RESULT_OFFSET] == 0x84) {
        return FANLINE_SMC_KEY_NOT_FOUND;
    }
    if (output[SMC_RESULT_OFFSET] != 0) {
        return FANLINE_SMC_TRANSPORT_FAILED;
    }

    uint32_t size = get_native_u32(output, SMC_KEY_INFO_SIZE_OFFSET);
    uint32_t type = get_native_u32(output, SMC_KEY_INFO_TYPE_OFFSET);
    if (size == 0 || size > 32) {
        return FANLINE_SMC_KEY_UNAVAILABLE;
    }
    if (memcmp(key, "Ftst", 4) == 0) {
        handle->firmware_handoff_seen = 1;
    }

    memset(input, 0, sizeof(input));
    memset(output, 0, sizeof(output));
    put_key(input, key);
    input[SMC_COMMAND_OFFSET] = SMC_READ_BYTES;
    put_native_u32(input, SMC_KEY_INFO_SIZE_OFFSET, size);
    if (smc_call(handle, input, output) != FANLINE_SMC_OK) {
        return FANLINE_SMC_TRANSPORT_FAILED;
    }
    if (output[SMC_RESULT_OFFSET] != 0) {
        return FANLINE_SMC_TRANSPORT_FAILED;
    }

    memcpy(out_bytes, output + SMC_BYTES_OFFSET, size);
    if (size < 32) {
        memset(out_bytes + size, 0, 32 - size);
    }
    *out_size = size;
    type_from_u32(type, out_type);
    return FANLINE_SMC_OK;
}

static int smc_write(FanlineSMCHandle *handle,
                     const char key[4],
                     const uint8_t *bytes,
                     uint32_t size) {
    if (handle == NULL || bytes == NULL || size == 0 || size > 32) {
        return FANLINE_SMC_INVALID_ARGUMENT;
    }

    uint8_t input[SMC_PACKET_SIZE] = {0};
    uint8_t output[SMC_PACKET_SIZE] = {0};
    put_key(input, key);
    input[SMC_COMMAND_OFFSET] = 6; /* private AppleSMC write-bytes command */
    put_native_u32(input, SMC_KEY_INFO_SIZE_OFFSET, size);
    memcpy(input + SMC_BYTES_OFFSET, bytes, size);
    if (smc_call(handle, input, output) != FANLINE_SMC_OK) {
        return FANLINE_SMC_TRANSPORT_FAILED;
    }
    /* IOKit can report success while SMC firmware rejects the operation. */
    return output[SMC_RESULT_OFFSET] == 0 ? FANLINE_SMC_OK : FANLINE_SMC_TRANSPORT_FAILED;
}

static int decode_value(const uint8_t bytes[32], uint32_t size, const char type[5], double *out_value) {
    if (bytes == NULL || type == NULL || out_value == NULL || size == 0 || size > 32) {
        return FANLINE_SMC_INVALID_ARGUMENT;
    }

    double value = 0;
    if (memcmp(type, "ui8 ", 4) == 0 && size >= 1) {
        value = (double)bytes[0];
    } else if (memcmp(type, "ui16", 4) == 0 && size >= 2) {
        value = (double)(((uint16_t)bytes[0] << 8) | bytes[1]);
    } else if (memcmp(type, "ui32", 4) == 0 && size >= 4) {
        value = (double)(((uint32_t)bytes[0] << 24) |
                         ((uint32_t)bytes[1] << 16) |
                         ((uint32_t)bytes[2] << 8) |
                         bytes[3]);
    } else if (memcmp(type, "sp78", 4) == 0 && size >= 2) {
        int16_t raw = (int16_t)(((uint16_t)bytes[0] << 8) | bytes[1]);
        value = (double)raw / 256.0;
    } else if (memcmp(type, "sp87", 4) == 0 && size >= 2) {
        int16_t raw = (int16_t)(((uint16_t)bytes[0] << 8) | bytes[1]);
        value = (double)raw / 128.0;
    } else if (memcmp(type, "sp4b", 4) == 0 && size >= 2) {
        uint16_t raw = ((uint16_t)bytes[0] << 8) | bytes[1];
        value = (double)raw / 2048.0;
    } else if (memcmp(type, "sp5a", 4) == 0 && size >= 2) {
        uint16_t raw = ((uint16_t)bytes[0] << 8) | bytes[1];
        value = (double)raw / 1024.0;
    } else if (memcmp(type, "sp69", 4) == 0 && size >= 2) {
        uint16_t raw = ((uint16_t)bytes[0] << 8) | bytes[1];
        value = (double)raw / 512.0;
    } else if (memcmp(type, "sp96", 4) == 0 && size >= 2) {
        uint16_t raw = ((uint16_t)bytes[0] << 8) | bytes[1];
        value = (double)raw / 64.0;
    } else if (memcmp(type, "spf0", 4) == 0 && size >= 2) {
        int16_t raw = (int16_t)(((uint16_t)bytes[0] << 8) | bytes[1]);
        value = (double)raw;
    } else if (memcmp(type, "fpe2", 4) == 0 && size >= 2) {
        uint16_t raw = ((uint16_t)bytes[0] << 8) | bytes[1];
        value = (double)(raw >> 2);
    } else if (memcmp(type, "flt ", 4) == 0 && size >= sizeof(float)) {
        float raw = 0;
        memcpy(&raw, bytes, sizeof(raw));
        value = (double)raw;
    } else {
        return FANLINE_SMC_INVALID_READING;
    }

    if (!isfinite(value)) {
        return FANLINE_SMC_INVALID_READING;
    }
    *out_value = value;
    return FANLINE_SMC_OK;
}

static int read_value(FanlineSMCHandle *handle, const char key[4], double *out_value) {
    uint8_t bytes[32] = {0};
    uint32_t size = 0;
    char type[5] = {0};
    int result = smc_read(handle, key, bytes, &size, type);
    if (result != FANLINE_SMC_OK) {
        return result;
    }
    return decode_value(bytes, size, type, out_value);
}

#if defined(__arm64__) || defined(__aarch64__)
static int read_byte(FanlineSMCHandle *handle, const char key[4], uint8_t *out_value) {
    uint8_t bytes[32] = {0};
    uint32_t size = 0;
    char type[5] = {0};
    int result = smc_read(handle, key, bytes, &size, type);
    if (result != FANLINE_SMC_OK || size < 1 || out_value == NULL) {
        return result == FANLINE_SMC_OK ? FANLINE_SMC_INVALID_READING : result;
    }
    if (memcmp(type, "ui8 ", 4) != 0 && memcmp(type, "ui16", 4) != 0) {
        return FANLINE_SMC_INVALID_READING;
    }
    *out_value = bytes[0];
    return FANLINE_SMC_OK;
}
#endif

static void update_max(double value, double *maximum, uint8_t *has_value) {
    if (!isfinite(value) || value <= 0 || value > 130) {
        return;
    }
    if (!*has_value || value > *maximum) {
        *maximum = value;
        *has_value = 1;
    }
}

#if defined(__arm64__) || defined(__aarch64__)
static int read_apple_silicon_temperatures(double *cpu_temperature,
                                           uint8_t *has_cpu,
                                           double *gpu_temperature,
                                           uint8_t *has_gpu,
                                           uint8_t *has_soc_die) {
    if (cpu_temperature == NULL || has_cpu == NULL || gpu_temperature == NULL ||
        has_gpu == NULL || has_soc_die == NULL) {
        return FANLINE_SMC_INVALID_ARGUMENT;
    }

    IOHIDEventSystemClientRef system = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (system == NULL) {
        return FANLINE_SMC_SERVICE_UNAVAILABLE;
    }

    int32_t page = FANLINE_HID_APPLE_VENDOR_PAGE;
    int32_t usage = FANLINE_HID_TEMPERATURE_USAGE;
    const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
    const void *values[] = {
        CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &page),
        CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &usage)
    };
    CFDictionaryRef matching = CFDictionaryCreate(kCFAllocatorDefault,
                                                  keys,
                                                  values,
                                                  2,
                                                  &kCFTypeDictionaryKeyCallBacks,
                                                  &kCFTypeDictionaryValueCallBacks);
    if (values[0] != NULL) CFRelease(values[0]);
    if (values[1] != NULL) CFRelease(values[1]);

    if (matching == NULL) {
        if (matching != NULL) CFRelease(matching);
        CFRelease(system);
        return FANLINE_SMC_SERVICE_UNAVAILABLE;
    }
    /* This legacy HID symbol is not declared in the SDK. Its return value is
     * not a status contract on all macOS releases, so do not interpret a
     * non-zero register value as failure. */
    (void)IOHIDEventSystemClientSetMatching(system, matching);
    CFRelease(matching);

    CFArrayRef services = IOHIDEventSystemClientCopyServices(system);
    if (services == NULL) {
        CFRelease(system);
        return FANLINE_SMC_SERVICE_UNAVAILABLE;
    }

    CFIndex count = CFArrayGetCount(services);
    for (CFIndex index = 0; index < count; index++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, index);
        if (service == NULL) continue;

        CFTypeRef product = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
        char name[256] = {0};
        if (product != NULL && CFGetTypeID(product) == CFStringGetTypeID()) {
            CFStringGetCString((CFStringRef)product, name, sizeof(name), kCFStringEncodingUTF8);
        }
        if (product != NULL) CFRelease(product);

        /* These are Apple's built-in CPU/GPU meter products.  Do not include
         * arbitrary HID temperature devices in the default control source. */
        int source = 0;
        if (strstr(name, "pACC MTR Temp Sensor") != NULL ||
            strstr(name, "eACC MTR Temp Sensor") != NULL) {
            source = 1;
        } else if (strstr(name, "GPU MTR Temp Sensor") != NULL) {
            source = 2;
        } else if (strncmp(name, "PMU tdie", 8) == 0 ||
                   strncmp(name, "PMU2 tdie", 9) == 0) {
            /* Current M-series systems expose the CPU/GPU unified die only
             * through these PMU products; there is no named GPU sensor. */
            source = 3;
        }
        if (source == 0) continue;

        FanlineIOHIDEventRef event = IOHIDServiceClientCopyEvent(service,
                                                                 FANLINE_HID_TEMPERATURE_EVENT,
                                                                 0,
                                                                 0);
        if (event == NULL) continue;
        double value = IOHIDEventGetFloatValue(event, FANLINE_HID_TEMPERATURE_EVENT << 16);
        CFRelease(event);
        if (!isfinite(value) || value < 0 || value > 130) continue;

        if (source == 1 || source == 3) {
            update_max(value, cpu_temperature, has_cpu);
            if (source == 3 && has_soc_die != NULL) {
                *has_soc_die = 1;
            }
        } else {
            update_max(value, gpu_temperature, has_gpu);
        }
    }

    CFRelease(services);
    CFRelease(system);
    return FANLINE_SMC_OK;
}
#endif

static void read_smc_temperatures(FanlineSMCHandle *handle,
                                  double *cpu_temperature,
                                  uint8_t *has_cpu,
                                  double *gpu_temperature,
                                  uint8_t *has_gpu) {
    /* The keys are documented here as source families rather than exposed as
     * a user-selectable arbitrary sensor list.  We report the maximum valid
     * CPU/GPU die or proximity source available on this machine. */
    static const char *const cpu_keys[] = {"TC0P", "TC0D", "TC0H", "TC0E", "TC1C"};
    static const char *const gpu_keys[] = {"TG0P", "TG0D", "TG0H", "TG1D"};

    for (size_t index = 0; index < sizeof(cpu_keys) / sizeof(cpu_keys[0]); index++) {
        double value = 0;
        if (read_value(handle, cpu_keys[index], &value) == FANLINE_SMC_OK) {
            update_max(value, cpu_temperature, has_cpu);
        }
    }
    for (size_t index = 0; index < sizeof(gpu_keys) / sizeof(gpu_keys[0]); index++) {
        double value = 0;
        if (read_value(handle, gpu_keys[index], &value) == FANLINE_SMC_OK) {
            update_max(value, gpu_temperature, has_gpu);
        }
    }
}

#if defined(__arm64__) || defined(__aarch64__)
static int read_mode(FanlineSMCHandle *handle, int fan_id, uint8_t *out_mode) {
    char lower_key[5] = {'F', '0', 'm', 'd', '\0'};
    char upper_key[5] = {'F', '0', 'M', 'd', '\0'};
    lower_key[1] = (char)('0' + fan_id);
    upper_key[1] = (char)('0' + fan_id);

    if (handle->mode_key_lower < 0) {
        uint8_t ignored = 0;
        handle->mode_key_lower = read_byte(handle, "F0md", &ignored) == FANLINE_SMC_OK ? 1 : 0;
    }
    return read_byte(handle,
                     handle->mode_key_lower ? lower_key : upper_key,
                     out_mode);
}
#endif

#if !defined(__arm64__) && !defined(__aarch64__)
static int read_intel_modes(FanlineSMCHandle *handle, uint16_t *out_mask) {
    uint8_t bytes[32] = {0};
    uint32_t size = 0;
    char type[5] = {0};
    int result = smc_read(handle, "FS! ", bytes, &size, type);
    if (result != FANLINE_SMC_OK || size < 1 || out_mask == NULL) {
        return result;
    }
    if (memcmp(type, "ui8 ", 4) == 0) {
        *out_mask = bytes[0];
        return FANLINE_SMC_OK;
    }
    if (memcmp(type, "ui16", 4) == 0 && size >= 2) {
        *out_mask = (uint16_t)(((uint16_t)bytes[0] << 8) | bytes[1]);
        return FANLINE_SMC_OK;
    }
    return FANLINE_SMC_INVALID_READING;
}
#endif

int32_t fanline_smc_open(FanlineSMCHandle **out_handle) {
    if (out_handle == NULL) return FANLINE_SMC_INVALID_ARGUMENT;
    *out_handle = NULL;

    CFMutableDictionaryRef matching = IOServiceMatching("AppleSMC");
    if (matching == NULL) return FANLINE_SMC_SERVICE_UNAVAILABLE;

    io_iterator_t iterator = IO_OBJECT_NULL;
    kern_return_t result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator);
    if (result != KERN_SUCCESS) return FANLINE_SMC_SERVICE_UNAVAILABLE;

    io_service_t service = IOIteratorNext(iterator);
    IOObjectRelease(iterator);
    if (service == IO_OBJECT_NULL) return FANLINE_SMC_SERVICE_UNAVAILABLE;

    io_connect_t connection = IO_OBJECT_NULL;
    result = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    if (result != KERN_SUCCESS || connection == IO_OBJECT_NULL) {
        return FANLINE_SMC_OPEN_FAILED;
    }

    FanlineSMCHandle *handle = (FanlineSMCHandle *)calloc(1, sizeof(FanlineSMCHandle));
    if (handle == NULL) {
        IOServiceClose(connection);
        return FANLINE_SMC_OPEN_FAILED;
    }
    handle->connection = connection;
    handle->mode_key_lower = -1;
    pthread_mutex_init(&handle->lock, NULL);
    *out_handle = handle;
    return FANLINE_SMC_OK;
}

void fanline_smc_close(FanlineSMCHandle *handle) {
    if (handle == NULL) return;
    pthread_mutex_lock(&handle->lock);
    if (handle->connection != IO_OBJECT_NULL) {
        IOServiceClose(handle->connection);
        handle->connection = IO_OBJECT_NULL;
    }
    pthread_mutex_unlock(&handle->lock);
    pthread_mutex_destroy(&handle->lock);
    free(handle);
}

int32_t fanline_smc_snapshot(FanlineSMCHandle *handle, FanlineSMCSnapshot *out_snapshot) {
    if (handle == NULL || out_snapshot == NULL) return FANLINE_SMC_INVALID_ARGUMENT;
    memset(out_snapshot, 0, sizeof(*out_snapshot));

    pthread_mutex_lock(&handle->lock);

    double fan_count_value = 0;
    int result = read_value(handle, "FNum", &fan_count_value);
    if (result != FANLINE_SMC_OK || fan_count_value < 1 || fan_count_value > FANLINE_SMC_MAX_FANS) {
        pthread_mutex_unlock(&handle->lock);
        return FANLINE_SMC_NO_FANS;
    }

#if !defined(__arm64__) && !defined(__aarch64__)
    uint16_t intel_mode_mask = 0;
    int intel_mode_result = read_intel_modes(handle, &intel_mode_mask);
#endif

    int fan_count = (int)fan_count_value;
    uint8_t first_mode = 0;
    uint8_t have_first_mode = 0;
    uint8_t all_modes_same = 1;
    uint8_t all_modes_valid = 1;
    uint8_t all_fans_valid = 1;
    for (int index = 0; index < fan_count; index++) {
        char actual_key[5] = {'F', '0', 'A', 'c', '\0'};
        char min_key[5] = {'F', '0', 'M', 'n', '\0'};
        char max_key[5] = {'F', '0', 'M', 'x', '\0'};
        actual_key[1] = (char)('0' + index);
        min_key[1] = (char)('0' + index);
        max_key[1] = (char)('0' + index);

        double actual = 0;
        double minimum = 0;
        double maximum = 0;
        if (read_value(handle, actual_key, &actual) != FANLINE_SMC_OK ||
            read_value(handle, min_key, &minimum) != FANLINE_SMC_OK ||
            read_value(handle, max_key, &maximum) != FANLINE_SMC_OK ||
            !isfinite(actual) || !isfinite(minimum) || !isfinite(maximum) ||
            actual < 0 || minimum < 0 || maximum <= 0 || minimum > maximum) {
            /* Never return a partial fan array: the helper must not apply
             * control to a subset while presenting it as the complete
             * hardware inventory. */
            all_fans_valid = 0;
            continue;
        }

        FanlineSMCFan *fan = &out_snapshot->fans[out_snapshot->fan_count++];
        fan->id = index;
        fan->actual_rpm = actual;
        fan->min_rpm = minimum;
        fan->max_rpm = maximum;

        char target_key[5] = {'F', '0', 'T', 'g', '\0'};
        target_key[1] = (char)('0' + index);
        double target = 0;
        if (read_value(handle, target_key, &target) == FANLINE_SMC_OK &&
            isfinite(target) && target >= 0 && target <= maximum) {
            fan->target_rpm = target;
            fan->target_valid = 1;
        }

        uint8_t mode = 0;
        int mode_result = FANLINE_SMC_KEY_UNAVAILABLE;
#if defined(__arm64__) || defined(__aarch64__)
        mode_result = read_mode(handle, index, &mode);
#else
        mode_result = intel_mode_result;
        mode = (intel_mode_mask & (uint16_t)(1u << index)) != 0 ? 1 : 0;
#endif
        fan->mode = mode;
        fan->mode_valid = mode_result == FANLINE_SMC_OK ? 1 : 0;
        if (!fan->mode_valid) {
            all_modes_valid = 0;
        } else if (!have_first_mode) {
            first_mode = mode;
            have_first_mode = 1;
        } else if (mode != first_mode) {
            all_modes_same = 0;
        }
    }

    if (out_snapshot->fan_count == 0) {
        pthread_mutex_unlock(&handle->lock);
        return FANLINE_SMC_NO_FANS;
    }
    if (!all_fans_valid || out_snapshot->fan_count != (uint32_t)fan_count) {
        pthread_mutex_unlock(&handle->lock);
        return FANLINE_SMC_INVALID_READING;
    }

    /* An aggregate mode is meaningful only when every fan's mode was read
     * successfully and all fans report the same mode. In a mixed/partial
     * result, expose an invalid aggregate so the helper's per-fan read-back
     * check cannot mistake one failed fan for a fully controlled set. */
    out_snapshot->mode_valid = all_modes_valid && all_modes_same && have_first_mode;
    out_snapshot->mode = out_snapshot->mode_valid ? first_mode : 0;

    double cpu_temperature = 0;
    double gpu_temperature = 0;
    uint8_t has_cpu = 0;
    uint8_t has_gpu = 0;
    uint8_t has_soc_die = 0;
    read_smc_temperatures(handle, &cpu_temperature, &has_cpu, &gpu_temperature, &has_gpu);
#if defined(__arm64__) || defined(__aarch64__)
    (void)read_apple_silicon_temperatures(&cpu_temperature,
                                          &has_cpu,
                                          &gpu_temperature,
                                          &has_gpu,
                                          &has_soc_die);
#endif

    out_snapshot->cpu_temperature = cpu_temperature;
    out_snapshot->gpu_temperature = gpu_temperature;
    out_snapshot->has_cpu_temperature = has_cpu;
    out_snapshot->has_gpu_temperature = has_gpu;
    out_snapshot->has_temperature = has_cpu || has_gpu;
    out_snapshot->has_soc_die_temperature = has_soc_die;
    if (has_cpu && has_gpu) {
        out_snapshot->temperature = cpu_temperature > gpu_temperature ? cpu_temperature : gpu_temperature;
    } else if (has_cpu) {
        out_snapshot->temperature = cpu_temperature;
    } else if (has_gpu) {
        out_snapshot->temperature = gpu_temperature;
    }

    pthread_mutex_unlock(&handle->lock);
    return FANLINE_SMC_OK;
}

int32_t fanline_smc_snapshot_get_fan(const FanlineSMCSnapshot *snapshot,
                                     uint32_t index,
                                     FanlineSMCFan *out_fan) {
    if (snapshot == NULL || out_fan == NULL || index >= snapshot->fan_count ||
        index >= FANLINE_SMC_MAX_FANS) {
        return FANLINE_SMC_INVALID_ARGUMENT;
    }
    *out_fan = snapshot->fans[index];
    return FANLINE_SMC_OK;
}

static int read_fan_count(FanlineSMCHandle *handle, int *out_count) {
    double value = 0;
    int result = read_value(handle, "FNum", &value);
    if (result != FANLINE_SMC_OK || !isfinite(value) || value < 1 || value > FANLINE_SMC_MAX_FANS) {
        return FANLINE_SMC_NO_FANS;
    }
    *out_count = (int)value;
    return FANLINE_SMC_OK;
}

#if defined(__arm64__) || defined(__aarch64__)
static void make_mode_key(FanlineSMCHandle *handle, int fan_id, char out_key[5]) {
    out_key[0] = 'F';
    out_key[1] = (char)('0' + fan_id);
    out_key[2] = handle->mode_key_lower ? 'm' : 'M';
    out_key[3] = 'd';
    out_key[4] = '\0';
}

static int write_mode_byte(FanlineSMCHandle *handle, int fan_id, uint8_t mode) {
    char key[5] = {0};
    make_mode_key(handle, fan_id, key);
    uint8_t current[32] = {0};
    uint32_t size = 0;
    char type[5] = {0};
    int result = smc_read(handle, key, current, &size, type);
    if (result != FANLINE_SMC_OK || size < 1) return result;
    current[0] = mode;
    return smc_write(handle, key, current, size);
}

static int unlock_fan(FanlineSMCHandle *handle, int fan_id) {
    int result = write_mode_byte(handle, fan_id, 1);
    if (result == FANLINE_SMC_OK) return FANLINE_SMC_OK;
    /* The Ftst hand-off used by some third-party tools can block for several
     * seconds while thermalmonitord yields. Fanline fails closed instead of
     * blocking an XPC request or letting a lease expire mid-operation. */
    (void)result;
    return FANLINE_SMC_UNSUPPORTED_CONTROL;
}
#endif

int32_t fanline_smc_set_automatic(FanlineSMCHandle *handle) {
    if (handle == NULL) return FANLINE_SMC_INVALID_ARGUMENT;
    pthread_mutex_lock(&handle->lock);
    int count = 0;
    int result = read_fan_count(handle, &count);
    if (result != FANLINE_SMC_OK) {
        pthread_mutex_unlock(&handle->lock);
        return result;
    }

#if defined(__arm64__) || defined(__aarch64__)
    if (handle->mode_key_lower < 0) {
        uint8_t ignored = 0;
        handle->mode_key_lower = read_byte(handle, "F0md", &ignored) == FANLINE_SMC_OK ? 1 : 0;
    }
    int first_error = FANLINE_SMC_OK;
    for (int index = 0; index < count; index++) {
        result = write_mode_byte(handle, index, 0);
        if (result != FANLINE_SMC_OK) {
            if (first_error == FANLINE_SMC_OK) first_error = result;
            continue;
        }

        char target_key[5] = {'F', '0', 'T', 'g', '\0'};
        target_key[1] = (char)('0' + index);
        uint8_t bytes[32] = {0};
        uint32_t size = 0;
        char type[5] = {0};
        if (smc_read(handle, target_key, bytes, &size, type) == FANLINE_SMC_OK && size >= 4) {
            memset(bytes, 0, size);
            result = smc_write(handle, target_key, bytes, size);
            if (result != FANLINE_SMC_OK && first_error == FANLINE_SMC_OK) {
                first_error = result;
            }
        }
    }
    result = first_error;
#else
    int first_error = FANLINE_SMC_OK;
    for (int index = 0; index < count; index++) {
        char mode_key[5] = {'F', '0', 'M', 'd', '\0'};
        mode_key[1] = (char)('0' + index);
        uint8_t bytes[32] = {0};
        uint32_t size = 0;
        char type[5] = {0};
        result = smc_read(handle, mode_key, bytes, &size, type);
        if (result == FANLINE_SMC_OK && size >= 1) {
            bytes[0] = 0;
            result = smc_write(handle, mode_key, bytes, size);
        } else if (result == FANLINE_SMC_OK) {
            result = FANLINE_SMC_INVALID_READING;
        }
        if (result != FANLINE_SMC_OK && first_error == FANLINE_SMC_OK) {
            first_error = result;
        }
    }
    {
        uint8_t bytes[32] = {0};
        uint32_t size = 0;
        char type[5] = {0};
        result = smc_read(handle, "FS! ", bytes, &size, type);
        if (result == FANLINE_SMC_OK && size >= 1) {
            memset(bytes, 0, size);
            result = smc_write(handle, "FS! ", bytes, size);
        }
        if (result == FANLINE_SMC_OK && size == 0) {
            result = FANLINE_SMC_INVALID_READING;
        }
        if (result != FANLINE_SMC_OK && first_error == FANLINE_SMC_OK) {
            first_error = result;
        }
    }
    result = first_error;
#endif

    pthread_mutex_unlock(&handle->lock);
    return result;
}

#if defined(__arm64__) || defined(__aarch64__)
static int set_firmware_handoff_locked(FanlineSMCHandle *handle, uint8_t enabled) {
    uint8_t bytes[32] = {0};
    uint32_t size = 0;
    char type[5] = {0};
    int result = smc_read(handle, "Ftst", bytes, &size, type);
    /* Some Apple Silicon controllers expose F%dmd/F%dTg without Ftst.
     * Only an explicit absent-key response makes handoff a no-op. The
     * helper still verifies every manual target and automatic recovery. */
    if (result == FANLINE_SMC_KEY_NOT_FOUND && !handle->firmware_handoff_seen) {
        return FANLINE_SMC_OK;
    }
    if (result != FANLINE_SMC_OK || size < 1) {
        return result == FANLINE_SMC_OK ? FANLINE_SMC_UNSUPPORTED_CONTROL : result;
    }
    if (memcmp(type, "ui8 ", 4) != 0 && memcmp(type, "ui16", 4) != 0) {
        return FANLINE_SMC_UNSUPPORTED_CONTROL;
    }
    uint16_t current = 0;
    if (memcmp(type, "ui16", 4) == 0) {
        if (size < 2) return FANLINE_SMC_INVALID_READING;
        current = (uint16_t)(((uint16_t)bytes[0] << 8) | bytes[1]);
    } else {
        current = bytes[0];
    }
    uint16_t desired = enabled ? 1 : 0;
    if (current == desired) {
        return FANLINE_SMC_OK;
    }

    if (memcmp(type, "ui16", 4) == 0) {
        bytes[0] = (uint8_t)(desired >> 8);
        bytes[1] = (uint8_t)desired;
    } else {
        bytes[0] = (uint8_t)desired;
    }
    int write_result = smc_write(handle, "Ftst", bytes, size);
    if (write_result != FANLINE_SMC_OK) return write_result;

    uint8_t verified_bytes[32] = {0};
    uint32_t verified_size = 0;
    char verified_type[5] = {0};
    int read_result = smc_read(handle, "Ftst", verified_bytes, &verified_size, verified_type);
    if (read_result != FANLINE_SMC_OK || verified_size < 1 ||
        memcmp(verified_type, type, 4) != 0) {
        return FANLINE_SMC_TRANSPORT_FAILED;
    }
    uint16_t verified = 0;
    if (memcmp(verified_type, "ui16", 4) == 0) {
        if (verified_size < 2) return FANLINE_SMC_INVALID_READING;
        verified = (uint16_t)(((uint16_t)verified_bytes[0] << 8) | verified_bytes[1]);
    } else {
        verified = verified_bytes[0];
    }
    return verified == desired ? FANLINE_SMC_OK : FANLINE_SMC_TRANSPORT_FAILED;
}
#endif

int32_t fanline_smc_set_firmware_handoff(FanlineSMCHandle *handle, uint8_t enabled) {
    if (handle == NULL) return FANLINE_SMC_INVALID_ARGUMENT;
    pthread_mutex_lock(&handle->lock);
#if defined(__arm64__) || defined(__aarch64__)
    int result = set_firmware_handoff_locked(handle, enabled);
#else
    (void)enabled;
    int result = FANLINE_SMC_UNSUPPORTED_CONTROL;
#endif
    pthread_mutex_unlock(&handle->lock);
    return result;
}

int32_t fanline_smc_set_speed(FanlineSMCHandle *handle, uint32_t fan_id, double rpm) {
    if (handle == NULL || !isfinite(rpm) || rpm < 0) return FANLINE_SMC_INVALID_ARGUMENT;
    pthread_mutex_lock(&handle->lock);
    int count = 0;
    int result = read_fan_count(handle, &count);
    if (result != FANLINE_SMC_OK || fan_id >= (uint32_t)count) {
        pthread_mutex_unlock(&handle->lock);
        return result == FANLINE_SMC_OK ? FANLINE_SMC_INVALID_ARGUMENT : result;
    }

    char min_key[5] = {'F', '0', 'M', 'n', '\0'};
    char max_key[5] = {'F', '0', 'M', 'x', '\0'};
    min_key[1] = (char)('0' + fan_id);
    max_key[1] = (char)('0' + fan_id);
    double minimum = 0;
    double maximum = 0;
    if (read_value(handle, min_key, &minimum) != FANLINE_SMC_OK ||
        read_value(handle, max_key, &maximum) != FANLINE_SMC_OK ||
        !isfinite(minimum) || !isfinite(maximum) || minimum < 0 || maximum <= 0 || minimum > maximum) {
        pthread_mutex_unlock(&handle->lock);
        return FANLINE_SMC_INVALID_READING;
    }
    double target_rpm = rpm < minimum ? minimum : (rpm > maximum ? maximum : rpm);

#if defined(__arm64__) || defined(__aarch64__)
    if (handle->mode_key_lower < 0) {
        uint8_t ignored = 0;
        handle->mode_key_lower = read_byte(handle, "F0md", &ignored) == FANLINE_SMC_OK ? 1 : 0;
    }
    result = unlock_fan(handle, (int)fan_id);
    if (result != FANLINE_SMC_OK) {
        pthread_mutex_unlock(&handle->lock);
        return result;
    }
#else
    char mode_key[5] = {'F', '0', 'M', 'd', '\0'};
    mode_key[1] = (char)('0' + fan_id);
    uint8_t mode_bytes[32] = {0};
    uint32_t mode_size = 0;
    char mode_type[5] = {0};
    result = smc_read(handle, mode_key, mode_bytes, &mode_size, mode_type);
    if (result == FANLINE_SMC_OK && mode_size >= 1) {
        mode_bytes[0] = 1;
        result = smc_write(handle, mode_key, mode_bytes, mode_size);
    }
    if (result != FANLINE_SMC_OK) {
        pthread_mutex_unlock(&handle->lock);
        return result;
    }
    uint8_t mask_bytes[32] = {0};
    uint32_t mask_size = 0;
    char mask_type[5] = {0};
    result = smc_read(handle, "FS! ", mask_bytes, &mask_size, mask_type);
    if (result == FANLINE_SMC_OK && mask_size >= 1) {
        uint16_t mask = 0;
        if (memcmp(mask_type, "ui16", 4) == 0 && mask_size >= 2) {
            mask = (uint16_t)(((uint16_t)mask_bytes[0] << 8) | mask_bytes[1]);
            mask |= (uint16_t)(1u << fan_id);
            mask_bytes[0] = (uint8_t)(mask >> 8);
            mask_bytes[1] = (uint8_t)mask;
        } else {
            mask = mask_bytes[0] | (uint16_t)(1u << fan_id);
            mask_bytes[0] = (uint8_t)mask;
        }
        result = smc_write(handle, "FS! ", mask_bytes, mask_size);
    }
    if (result != FANLINE_SMC_OK) {
        pthread_mutex_unlock(&handle->lock);
        return result;
    }
#endif

    char target_key[5] = {'F', '0', 'T', 'g', '\0'};
    target_key[1] = (char)('0' + fan_id);
    uint8_t target_bytes[32] = {0};
    uint32_t target_size = 0;
    char target_type[5] = {0};
    result = smc_read(handle, target_key, target_bytes, &target_size, target_type);
    if (result == FANLINE_SMC_OK && target_size >= 2) {
        if (memcmp(target_type, "flt ", 4) == 0 && target_size >= sizeof(float)) {
            float value = (float)target_rpm;
            memcpy(target_bytes, &value, sizeof(value));
        } else if (memcmp(target_type, "fpe2", 4) == 0 && target_size >= 2) {
            uint16_t value = (uint16_t)llround(target_rpm * 4.0);
            target_bytes[0] = (uint8_t)(value >> 8);
            target_bytes[1] = (uint8_t)value;
        } else {
            result = FANLINE_SMC_INVALID_READING;
        }
        if (result == FANLINE_SMC_OK) {
            for (int attempt = 0; attempt < 10; attempt++) {
                result = smc_write(handle, target_key, target_bytes, target_size);
                if (result == FANLINE_SMC_OK) break;
                usleep(50 * 1000);
            }
        }
    } else if (result == FANLINE_SMC_OK) {
        result = FANLINE_SMC_INVALID_READING;
    }

    pthread_mutex_unlock(&handle->lock);
    return result;
}

const char *fanline_smc_error_string(int32_t code) {
    switch (code) {
        case FANLINE_SMC_OK: return "ok";
        case FANLINE_SMC_INVALID_ARGUMENT: return "invalid argument";
        case FANLINE_SMC_SERVICE_UNAVAILABLE: return "AppleSMC service unavailable";
        case FANLINE_SMC_OPEN_FAILED: return "AppleSMC user client could not be opened";
        case FANLINE_SMC_TRANSPORT_FAILED: return "AppleSMC read transport failed";
        case FANLINE_SMC_KEY_UNAVAILABLE: return "AppleSMC key unavailable";
        case FANLINE_SMC_NO_FANS: return "no readable fans";
        case FANLINE_SMC_INVALID_READING: return "invalid SMC reading";
        case FANLINE_SMC_UNSUPPORTED_CONTROL: return "fan control is unsupported on this model or OS";
        case FANLINE_SMC_KEY_NOT_FOUND: return "AppleSMC key does not exist on this controller";
        default: return "unknown AppleSMC error";
    }
}
