#ifndef ANIBEL_CORE_H
#define ANIBEL_CORE_H
#include <stdint.h>

// Calls block. Copy returned UTF-8 strings and release each with anibel_core_free.
// Reserve each request before scheduling; call even after cancellation to release it.
int64_t anibel_core_init(const char *config_json);
int32_t anibel_core_request_begin(int64_t handle, int64_t request_id);
void anibel_core_cancel(int64_t handle, int64_t request_id);
char *anibel_core_call(int64_t handle, const char *request_json);
char *anibel_core_events(int64_t handle);
void anibel_core_free(char *buffer);
void anibel_core_shutdown(int64_t handle);
#endif
