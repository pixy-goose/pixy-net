#include "../native/windows_dns.h"

// Optional live controls. Load once from beside the benchmark executable
// and resolve the symbol before any timed batch.
typedef int64_t (*control_batch)(bytes, int32_t, int32_t, px_endpoints, int64_t);
static HMODULE control_libraries[2];
static control_batch controls[2];

void dns_unload_controls(void) {
    for (int i = 0; i < 2; ++i) {
        if (control_libraries[i]) FreeLibrary(control_libraries[i]);
        control_libraries[i] = NULL;
        controls[i] = NULL;
    }
}

int32_t dns_load_controls(void) {
    const WCHAR *files[] = {L"pixy_dns_cpp.dll", L"pixy_dns_rust.dll"};
    for (int i = 0; i < 2; ++i) {
        control_libraries[i] = LoadLibraryExW(files[i], NULL,
            LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (control_libraries[i]) {
            controls[i] = (control_batch)GetProcAddress(control_libraries[i], "dns_control");
            if (controls[i]) continue;
        }
        int32_t error = (int32_t)GetLastError();
        dns_unload_controls();
        return error;
    }
    return 0;
}

int64_t dns_control_batch(int32_t method, bytes host, int32_t family, int32_t port,
                          px_endpoints expected, int64_t rounds) {
    if (method < 0 || method >= 2 || !controls[method]) return -1;
    return controls[method](host, family, port, expected, rounds);
}
