// Web requests by the system's NSURLSession (http.m), for Swift that has no Foundation.
#pragma once
#include <stddef.h>

typedef struct {
  const char *method, *url;
  const char **headers; // name, value, name, value ...
  int header_count;
  const void *body;
  size_t body_size;
  int has_body;
  double timeout;
} uvm_http_message;

typedef struct { double request_timeout, resource_timeout; int connections, cookies; } uvm_http_settings;
typedef struct uvm_http_session_s uvm_http_session_t;
typedef struct uvm_http_task_s uvm_http_task_t;

typedef struct {
  void (*redirect)(void *me, int status, const uvm_http_message *next, void (*answer)(void *to, const uvm_http_message *next_or_null), void *to);
  void (*response)(void *me, int status, const uvm_http_message *headers, void (*answer)(void *to, int go_on), void *to);
  void (*data)(void *me, const void *bytes, size_t size);
  void (*end)(void *me, int code, const char *text); // once, the last call; code 0: no error
} uvm_http_calls;

uvm_http_session_t *uvm_http_session(const uvm_http_settings *settings);
void uvm_http_session_end(uvm_http_session_t *session, int cancel);
void uvm_http_session_free(uvm_http_session_t *session);
uvm_http_task_t *uvm_http_start(uvm_http_session_t *session, const uvm_http_message *request, const uvm_http_calls *calls, void *me);
void uvm_http_cancel(uvm_http_task_t *task);
void uvm_http_free(uvm_http_task_t *task);
