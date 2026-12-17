/* Desktop runner: the same core and Lisp as the APK, with an echoing host. */
#include "rd.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static bool echo_host(void *user, const uint8_t *req, int32_t len, JanetBuffer *reply) {
    (void)user;
    janet_buffer_push_bytes(reply, req, len);
    return true;
}

static uint8_t *slurp_file(const char *path, long *len) {
    FILE *f = fopen(path, "rb");
    uint8_t *buf = NULL;
    if (!f) return NULL;
    if (fseek(f, 0, SEEK_END) == 0 && (*len = ftell(f)) >= 0 && fseek(f, 0, SEEK_SET) == 0) {
        buf = (uint8_t *)malloc((size_t)*len + 1);
        if (buf && fread(buf, 1, (size_t)*len, f) != (size_t)*len) {
            free(buf);
            buf = NULL;
        }
    }
    fclose(f);
    return buf;
}

int main(int argc, char **argv) {
    JanetBuffer result;
    int rc = 0;
    int first = 1;

    if (!rd_vm_init(echo_host, NULL)) return 1;
    if (argc > 2 && !strcmp(argv[1], "--budget")) {
        rd_vm_set_load_budget(strtol(argv[2], NULL, 10));
        first = 3;
    }
    janet_buffer_init(&result, 256);

    for (int i = first; i < argc && !rc; i++) {
        long len = 0;
        uint8_t *src = slurp_file(argv[i], &len);
        if (!src) {
            fprintf(stderr, "cannot read %s\n", argv[i]);
            rc = 1;
        } else if (!rd_vm_load(argv[i], src, (int32_t)len, &result)) {
            fprintf(stderr, "%.*s\n", (int)result.count, (const char *)result.data);
            rc = 1;
        }
        free(src);
    }
    fflush(stdout);
    janet_buffer_deinit(&result);
    rd_vm_shutdown();
    return rc;
}
