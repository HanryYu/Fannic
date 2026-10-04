/*
 * Host-side regression test for the AppleSMC firmware-handoff bridge.
 * Compile this file directly with clang; it replaces IOConnectCallStructMethod
 * with a deterministic packet mock and never opens a real AppleSMC client.
 */
#define IOConnectCallStructMethod mockIOConnectCallStructMethod
#include "../../Sources/CSMC/FanlineSMC.c"
#undef IOConnectCallStructMethod

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

typedef enum {
    MOCK_FTST_MISSING,
    MOCK_FTST_SUPPORTED,
    MOCK_FTST_TRANSPORT_ERROR,
    MOCK_FTST_OTHER_SMC_ERROR,
    MOCK_FTST_ZERO_SIZE,
    MOCK_FTST_BYTES_MISSING
} MockFtstScenario;

static MockFtstScenario scenario;
static uint8_t ftst_value;
static unsigned int metadata_reads;
static unsigned int data_reads;
static unsigned int ftst_writes;

kern_return_t mockIOConnectCallStructMethod(io_connect_t connection,
                                            uint32_t selector,
                                            const void *input_struct,
                                            size_t input_struct_count,
                                            void *output_struct,
                                            size_t *output_struct_count) {
    (void)connection;
    assert(selector == SMC_CALL_SELECTOR);
    assert(input_struct != NULL && input_struct_count == SMC_PACKET_SIZE);
    assert(output_struct != NULL && output_struct_count != NULL);

    const uint8_t *input = input_struct;
    uint8_t *output = output_struct;
    memset(output, 0, SMC_PACKET_SIZE);
    *output_struct_count = SMC_PACKET_SIZE;

    char key[5] = {0};
    key_from_u32(get_native_u32(input, SMC_KEY_OFFSET), key);
    if (memcmp(key, "Ftst", 4) != 0) {
        /* These cases exercise only the Ftst bridge, so any other key is a bug. */
        return kIOReturnBadArgument;
    }

    switch (input[SMC_COMMAND_OFFSET]) {
        case SMC_READ_KEY_INFO:
            metadata_reads++;
            if (scenario == MOCK_FTST_TRANSPORT_ERROR) return kIOReturnNotOpen;
            if (scenario == MOCK_FTST_MISSING ||
                (scenario == MOCK_FTST_BYTES_MISSING && metadata_reads > 1)) {
                output[SMC_RESULT_OFFSET] = 0x84; /* VirtualSMC SmcNotFound */
                return KERN_SUCCESS;
            }
            if (scenario == MOCK_FTST_OTHER_SMC_ERROR) {
                output[SMC_RESULT_OFFSET] = 0x01;
                return KERN_SUCCESS;
            }
            if (scenario == MOCK_FTST_ZERO_SIZE) {
                put_native_u32(output, SMC_KEY_INFO_SIZE_OFFSET, 0);
                return KERN_SUCCESS;
            }
            put_native_u32(output, SMC_KEY_INFO_SIZE_OFFSET, 1);
            put_native_u32(output, SMC_KEY_INFO_TYPE_OFFSET, fourcc("ui8 "));
            return KERN_SUCCESS;

        case SMC_READ_BYTES:
            data_reads++;
            if (scenario == MOCK_FTST_BYTES_MISSING) {
                output[SMC_RESULT_OFFSET] = 0x84;
                return KERN_SUCCESS;
            }
            output[SMC_BYTES_OFFSET] = ftst_value;
            return KERN_SUCCESS;

        case 6: /* AppleSMC write-bytes command */
            ftst_writes++;
            ftst_value = input[SMC_BYTES_OFFSET];
            return KERN_SUCCESS;

        default:
            return kIOReturnBadArgument;
    }
}

static FanlineSMCHandle *make_handle(void) {
    FanlineSMCHandle *handle = calloc(1, sizeof(*handle));
    assert(handle != NULL);
    handle->connection = (io_connect_t)1;
    handle->mode_key_lower = -1;
    assert(pthread_mutex_init(&handle->lock, NULL) == 0);
    return handle;
}

static void destroy_handle(FanlineSMCHandle *handle) {
    assert(pthread_mutex_destroy(&handle->lock) == 0);
    free(handle);
}

static void reset_mock(MockFtstScenario next_scenario, uint8_t initial_value) {
    scenario = next_scenario;
    ftst_value = initial_value;
    metadata_reads = 0;
    data_reads = 0;
    ftst_writes = 0;
}

static void test_missing_ftst_is_noop_without_writes(void) {
    for (int enabled = 0; enabled <= 1; enabled++) {
        reset_mock(MOCK_FTST_MISSING, 0);
        FanlineSMCHandle *handle = make_handle();
        int result = fanline_smc_set_firmware_handoff(handle, (uint8_t)enabled);
        assert(result == FANLINE_SMC_OK);
        assert(metadata_reads == 1);
        assert(data_reads == 0);
        assert(ftst_writes == 0);
        destroy_handle(handle);
    }
}

static void test_transport_and_other_smc_errors_are_not_absence(void) {
    const MockFtstScenario failures[] = {
        MOCK_FTST_TRANSPORT_ERROR,
        MOCK_FTST_OTHER_SMC_ERROR
    };
    for (size_t index = 0; index < sizeof(failures) / sizeof(failures[0]); index++) {
        reset_mock(failures[index], 0);
        FanlineSMCHandle *handle = make_handle();
        int result = fanline_smc_set_firmware_handoff(handle, 1);
        assert(result == FANLINE_SMC_TRANSPORT_FAILED);
        assert(ftst_writes == 0);
        destroy_handle(handle);
    }
}

static void test_zero_size_is_not_absence(void) {
    reset_mock(MOCK_FTST_ZERO_SIZE, 0);
    FanlineSMCHandle *handle = make_handle();
    int result = fanline_smc_set_firmware_handoff(handle, 1);
    assert(result == FANLINE_SMC_KEY_UNAVAILABLE);
    assert(ftst_writes == 0);
    destroy_handle(handle);
}

static void test_missing_during_data_read_is_not_absence(void) {
    reset_mock(MOCK_FTST_BYTES_MISSING, 0);
    FanlineSMCHandle *handle = make_handle();
    int result = fanline_smc_set_firmware_handoff(handle, 1);
    assert(result == FANLINE_SMC_TRANSPORT_FAILED);
    assert(metadata_reads == 1);
    assert(data_reads == 1);
    assert(ftst_writes == 0);
    destroy_handle(handle);
}

static void test_missing_after_ftst_was_seen_is_not_absence(void) {
    reset_mock(MOCK_FTST_SUPPORTED, 0);
    FanlineSMCHandle *handle = make_handle();
    assert(fanline_smc_set_firmware_handoff(handle, 1) == FANLINE_SMC_OK);
    assert(ftst_value == 1 && ftst_writes == 1);

    scenario = MOCK_FTST_MISSING;
    int result = fanline_smc_set_firmware_handoff(handle, 0);
    assert(result == FANLINE_SMC_KEY_NOT_FOUND);
    assert(ftst_writes == 1);
    destroy_handle(handle);
}

static void test_supported_ftst_keeps_write_and_readback(void) {
    reset_mock(MOCK_FTST_SUPPORTED, 0);
    FanlineSMCHandle *handle = make_handle();

    assert(fanline_smc_set_firmware_handoff(handle, 1) == FANLINE_SMC_OK);
    assert(ftst_value == 1);
    assert(ftst_writes == 1);
    assert(metadata_reads == 2);
    assert(data_reads == 2);

    assert(fanline_smc_set_firmware_handoff(handle, 0) == FANLINE_SMC_OK);
    assert(ftst_value == 0);
    assert(ftst_writes == 2);
    assert(metadata_reads == 4);
    assert(data_reads == 4);
    destroy_handle(handle);
}

int main(void) {
    test_missing_ftst_is_noop_without_writes();
    test_transport_and_other_smc_errors_are_not_absence();
    test_zero_size_is_not_absence();
    test_missing_during_data_read_is_not_absence();
    test_missing_after_ftst_was_seen_is_not_absence();
    test_supported_ftst_keeps_write_and_readback();
    puts("PASS: Ftst capability, transport, size, read-data, seen-key, and verified-write cases.");
    return 0;
}
