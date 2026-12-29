#include "tinyflow-blood.h"

#include <stdio.h>
#include <stdlib.h>

int main(void) {
    if (blood_thread_enter() != 0) {
        fputs("TinyFlow could not initialize the Blood runtime.\n", stderr);
        return EXIT_FAILURE;
    }

    tf_main();
    int32_t trap = blood_last_trap_code();
    if (trap != 0) {
        fprintf(stderr, "TinyFlow stopped with a Blood runtime error: %s\n", blood_last_trap_msg());
    }
    blood_thread_leave();
    return trap == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
