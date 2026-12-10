#include <arpa/inet.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const char type[5];
    const char *filename;
} IconEntry;

static const IconEntry entries[] = {
    {"icp4", "icon_16x16.png"},
    {"icp5", "icon_32x32.png"},
    {"icp6", "icon_32x32@2x.png"},
    {"ic07", "icon_128x128.png"},
    {"ic08", "icon_256x256.png"},
    {"ic09", "icon_512x512.png"},
    {"ic10", "icon_512x512@2x.png"},
};

static long file_size(FILE *file) {
    if (fseek(file, 0, SEEK_END) != 0) return -1;
    long size = ftell(file);
    rewind(file);
    return size;
}

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: make_icns ICONSET OUTPUT.icns\n");
        return 64;
    }

    uint32_t total = 8;
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); i++) {
        char path[4096];
        snprintf(path, sizeof(path), "%s/%s", argv[1], entries[i].filename);
        FILE *input = fopen(path, "rb");
        if (!input) { perror(path); return 1; }
        long size = file_size(input);
        fclose(input);
        if (size < 0 || (uint64_t)total + (uint64_t)size + 8 > UINT32_MAX) {
            fprintf(stderr, "invalid icon payload: %s\n", path);
            return 1;
        }
        total += (uint32_t)size + 8;
    }

    FILE *output = fopen(argv[2], "wb");
    if (!output) { perror(argv[2]); return 1; }
    uint32_t encoded = htonl(total);
    fwrite("icns", 1, 4, output);
    fwrite(&encoded, 1, 4, output);

    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); i++) {
        char path[4096];
        snprintf(path, sizeof(path), "%s/%s", argv[1], entries[i].filename);
        FILE *input = fopen(path, "rb");
        long size = file_size(input);
        uint32_t chunk_size = htonl((uint32_t)size + 8);
        fwrite(entries[i].type, 1, 4, output);
        fwrite(&chunk_size, 1, 4, output);

        unsigned char buffer[65536];
        size_t read_count;
        while ((read_count = fread(buffer, 1, sizeof(buffer), input)) > 0) {
            fwrite(buffer, 1, read_count, output);
        }
        fclose(input);
    }

    if (fclose(output) != 0) { perror(argv[2]); return 1; }
    return 0;
}
