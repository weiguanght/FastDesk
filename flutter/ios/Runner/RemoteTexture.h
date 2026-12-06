#include <stdint.h>

typedef int32_t (*FastDeskTexturePresent)(const char *, const void *, intptr_t,
                                        int32_t, int32_t, int32_t);

uint8_t fastdesk_ios_texture_enabled(void);
void fastdesk_ios_register_texture_present(FastDeskTexturePresent callback);
