/* NETDRIVES [FILE]: updates the network drives; with FILE open
 * meanwhile, which has to fail after that */
#include <stdio.h>
#include <string.h>
#include <zdos.h>

int main(int argc, char **argv) {
    char b[8];
    int32_t h = -1;
    if (argc > 1) {
        h = zdos->files->open(argv[1], strlen(argv[1]), ZDOS_READ);
        if (h < 0 || zdos->files->read(h, b, 4) != 4) return puts("not opened"), 2;
    }
    if (!zdos->drives->update_network()) return puts("refused"), 1;
    if (h >= 0) {
        int kept = zdos->files->read(h, b, 4) >= 0;
        zdos->files->close(h);
        puts(kept ? "still open" : "closed");
    }
    return puts("updated"), 0;
}
