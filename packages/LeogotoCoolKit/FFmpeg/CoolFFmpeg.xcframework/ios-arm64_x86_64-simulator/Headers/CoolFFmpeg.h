#pragma once
// Returns a negative AVERROR on failure. No network inputs.
typedef int (*CoolProgress)(void *context, double fraction);
int cool_convert(const char *input, const char *output, CoolProgress progress, void *context);

// Single-consumer pull decoder. Frame memory is valid until the next call.
typedef struct CoolReader CoolReader;
CoolReader *cool_open(const char *path);
void cool_close(CoolReader *r);
// 1 = new BGRA frame, 0 = unchanged, 2 = more decoding needed, negative = error.
int cool_frame(CoolReader *r, double seconds, unsigned char **pixels, int *width, int *height, int *stride);
