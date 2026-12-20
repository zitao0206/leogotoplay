#pragma once
// Returns a negative AVERROR on failure. No network inputs.
typedef int (*CoolProgress)(void *context, double fraction);
int cool_convert(const char *input, const char *output, CoolProgress progress, void *context);
