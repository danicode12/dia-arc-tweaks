// add_load_command: append one LC_LOAD_WEAK_DYLIB to a thin 64-bit Mach-O.
//
// Usage: add_load_command <mach-o file> <dylib install path>
//
// Refuses anything it does not fully understand: fat files, 32-bit files,
// a header with no room, or a file that already names the dylib. It writes
// only inside the existing header padding, so no other byte of the file moves.
// The code signature is invalid afterwards; the caller must re-sign.

#include <errno.h>
#include <fcntl.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void die(const char *msg) {
    fprintf(stderr, "add_load_command: %s\n", msg);
    exit(1);
}

int main(int argc, char **argv) {
    if (argc != 3) die("usage: add_load_command <mach-o file> <dylib install path>");
    const char *file = argv[1];
    const char *dylib = argv[2];
    size_t name_len = strlen(dylib);
    if (name_len == 0 || name_len > 1024) die("dylib path is empty or too long");

    int fd = open(file, O_RDWR | O_NOFOLLOW);
    if (fd < 0) { perror("add_load_command: open"); return 1; }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) die("not a regular file");

    struct mach_header_64 header;
    if (pread(fd, &header, sizeof header, 0) != (ssize_t)sizeof header) die("cannot read header");
    if (header.magic != MH_MAGIC_64) die("not a thin 64-bit Mach-O (fat and 32-bit files are refused)");
    if (header.filetype != MH_EXECUTE) die("not an executable");
    if (header.sizeofcmds > (1u << 20)) die("load commands are implausibly large");

    uint8_t *cmds = malloc(header.sizeofcmds);
    if (!cmds) die("out of memory");
    if (pread(fd, cmds, header.sizeofcmds, sizeof header) != (ssize_t)header.sizeofcmds)
        die("cannot read load commands");

    // Walk the existing commands: find where file content starts, and make
    // sure the dylib is not already named.
    uint64_t first_content = UINT64_MAX;
    uint32_t offset = 0;
    for (uint32_t i = 0; i < header.ncmds; i++) {
        // Written as subtractions so nothing can wrap around.
        if (header.sizeofcmds - offset < sizeof(struct load_command)) die("malformed load commands");
        struct load_command *lc = (struct load_command *)(cmds + offset);
        if (lc->cmdsize < sizeof(struct load_command) || lc->cmdsize % 8 != 0 ||
            lc->cmdsize > header.sizeofcmds - offset)
            die("malformed load command size");

        if (lc->cmd == LC_SEGMENT_64) {
            if (lc->cmdsize < sizeof(struct segment_command_64)) die("malformed segment");
            struct segment_command_64 *seg = (struct segment_command_64 *)lc;
            if (sizeof(struct segment_command_64) + (uint64_t)seg->nsects * sizeof(struct section_64) > lc->cmdsize)
                die("malformed segment sections");
            struct section_64 *sect = (struct section_64 *)(seg + 1);
            for (uint32_t s = 0; s < seg->nsects; s++) {
                uint8_t type = sect[s].flags & SECTION_TYPE;
                int zero_fill = type == S_ZEROFILL || type == S_GB_ZEROFILL || type == S_THREAD_LOCAL_ZEROFILL;
                if (!zero_fill && sect[s].offset != 0 && sect[s].offset < first_content)
                    first_content = sect[s].offset;
            }
        } else if (lc->cmd == LC_LOAD_DYLIB || lc->cmd == LC_LOAD_WEAK_DYLIB ||
                   lc->cmd == LC_REEXPORT_DYLIB || lc->cmd == LC_LAZY_LOAD_DYLIB) {
            struct dylib_command *dc = (struct dylib_command *)lc;
            uint32_t name_off = dc->dylib.name.offset;
            if (name_off < sizeof(struct dylib_command) || name_off >= lc->cmdsize) die("malformed dylib command");
            size_t max = lc->cmdsize - name_off;
            const char *existing = (const char *)lc + name_off;
            if (strnlen(existing, max) == name_len && memcmp(existing, dylib, name_len) == 0)
                die("this file already loads that dylib");
        }
        offset += lc->cmdsize;
    }
    if (offset != header.sizeofcmds) die("load commands do not add up");
    if (first_content == UINT64_MAX) die("no section content found");

    uint32_t new_size = (uint32_t)((sizeof(struct dylib_command) + name_len + 1 + 7) & ~(size_t)7);
    uint64_t end_of_cmds = sizeof header + (uint64_t)header.sizeofcmds;
    if (end_of_cmds + new_size > first_content) die("no room in the header for another load command");

    // The space we are about to use must be empty padding.
    uint8_t *pad = malloc(new_size);
    if (!pad) die("out of memory");
    if (pread(fd, pad, new_size, (off_t)end_of_cmds) != (ssize_t)new_size) die("cannot read padding");
    for (uint32_t i = 0; i < new_size; i++)
        if (pad[i] != 0) die("header padding is not empty");

    uint8_t *cmd = calloc(1, new_size);
    if (!cmd) die("out of memory");
    struct dylib_command *dc = (struct dylib_command *)cmd;
    dc->cmd = LC_LOAD_WEAK_DYLIB;
    dc->cmdsize = new_size;
    dc->dylib.name.offset = sizeof(struct dylib_command);
    dc->dylib.timestamp = 2;
    dc->dylib.current_version = 0x10000;
    dc->dylib.compatibility_version = 0x10000;
    memcpy(cmd + sizeof(struct dylib_command), dylib, name_len);

    if (pwrite(fd, cmd, new_size, (off_t)end_of_cmds) != (ssize_t)new_size) die("write failed");
    header.ncmds += 1;
    header.sizeofcmds += new_size;
    if (pwrite(fd, &header, sizeof header, 0) != (ssize_t)sizeof header) die("header write failed");
    if (fsync(fd) != 0) die("fsync failed");
    close(fd);
    return 0;
}
