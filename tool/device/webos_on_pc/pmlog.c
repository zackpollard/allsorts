// The log of the TV. Here it goes to the terminal.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// The beginning is what the TV's own library has there: programs read the level themselves.
typedef struct {
  int level;
  int flags;
  char name[64];
} Context;

enum { EVERYTHING = 7 };

static Context library = {EVERYTHING, 0, "library"};

int PmLogGetContext(const char* name, const Context** context) {
  Context* made = calloc(1, sizeof *made);
  made->level = EVERYTHING;
  snprintf(made->name, sizeof made->name, "%s", name ? name : "");
  *context = made;
  return 0;
}

const Context* PmLogGetContextInline(const char* name) {
  const Context* context;
  PmLogGetContext(name, &context);
  return context;
}

const Context* PmLogGetLibContext(void) { return &library; }

static void say(const Context* context, const char* id, const char* format, va_list values) {
  char text[4096];
  vsnprintf(text, sizeof text, format, values);
  fprintf(stderr, "[%s %s] %s\n", context ? context->name : "", id ? id : "", text);
}

int PmLogString_(const Context* context, int level, const char* text) {
  fprintf(stderr, "[%s] %s\n", context ? context->name : "", text);
  return 0;
}

int PmLogPrint_(const Context* context, int level, const char* format, ...) {
  va_list values;
  va_start(values, format);
  say(context, "", format, values);
  va_end(values);
  return 0;
}

int _PmLogMsgKV(const Context* context, int level, unsigned flags, const char* id, size_t count, const char* names,
                const char* formats, const char* format, ...) {
  va_list values;
  va_start(values, format);
  say(context, id, format, values);
  va_end(values);
  return 0;
}
