// atomic_swap: exchange two paths on the same volume in one step.
// Usage: atomic_swap <a> <b>
// After it succeeds, a holds what b held and b holds what a held. There is no
// moment at which either path is missing.
#include <stdio.h>
#include <sys/stdio.h>

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: atomic_swap <a> <b>\n"); return 2; }
    if (renamex_np(argv[1], argv[2], RENAME_SWAP) != 0) { perror("atomic_swap"); return 1; }
    return 0;
}
