// Probe add-on: proves the loader works. It changes nothing in Dia.
// On load it writes one line to the file named by ARCLOOK_PROBE_LOG, if set.
#import <Foundation/Foundation.h>

__attribute__((constructor)) static void arclook_probe(void) {
    if (getenv("ARCLOOK_SELFTEST")) return;
    const char *path = getenv("ARCLOOK_PROBE_LOG");
    if (!path) return;
    FILE *f = fopen(path, "a");
    if (!f) return;
    fprintf(f, "probe loaded pid=%d bundle=%s\n", getpid(),
            [[[NSBundle mainBundle] bundleIdentifier] UTF8String] ?: "?");
    fclose(f);
}
