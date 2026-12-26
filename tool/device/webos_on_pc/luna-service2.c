// The bus of the TV, on which programs ask its services. This writes down every question, says that every service is
// there and that the app is known, and otherwise answers with what answers.txt has for the end of the address, and with what comes
// on the pipe /run/luna: "<method> <json>". What a TV with webOS 11.2.0 refused to an app, it refuses in those words.
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// From glib, which needs no headers for this.
extern void* g_idle_source_new(void);
extern void g_source_set_callback(void*, int (*)(void*), void*, void*);
extern unsigned g_source_attach(void*, void*);
extern void g_source_unref(void*);
extern void* g_main_loop_get_context(void*);

typedef struct {
  void* context;
} LSHandle;

typedef struct {
  int uses;
  unsigned long token;
  char* payload;
} LSMessage;

typedef struct {
  int code;
  char* message;
  const char* file;
  int line;
  const char* function;
  void* padding;
  unsigned long magic;
} LSError;

void LSMessageUnref(LSMessage*);
typedef bool (*Listener)(LSHandle*, LSMessage*, void*);

enum { MOST_CALLS = 1000 };

static struct {
  LSHandle* handle;
  Listener listener;
  void* data;
  const char* method;
} calls[MOST_CALLS];
static unsigned long count;

typedef struct {
  unsigned long call;
  char* payload;
} Answer;

static int deliver(void* data) {
  Answer* answer = data;
  Listener listener = calls[answer->call].listener;
  if (listener) {
    LSMessage* message = calloc(1, sizeof *message);
    message->uses = 1;
    message->token = answer->call;
    message->payload = answer->payload;
    fprintf(stderr, "[bus] -> %s %s\n", calls[answer->call].method, answer->payload);
    listener(calls[answer->call].handle, message, calls[answer->call].data);
    LSMessageUnref(message);
  }
  free(answer);
  return 0;
}

static void answer(unsigned long call, const char* payload) {
  Answer* made = malloc(sizeof *made);
  made->call = call;
  made->payload = strdup(payload);
  void* source = g_idle_source_new();
  g_source_set_callback(source, deliver, made, NULL);
  g_source_attach(source, calls[call].handle->context);
  g_source_unref(source);
}

// With one of these words in it, a question is refused as a whole.
static const struct {
  const char* end;  // of the address
  const char* word;
  const char* reason;
} refusals[] = {
    {"/getConfigs", "tv.model.edidType", "Access denied error"},
    {"/getConfigs", "tv.hw.SoCOutputFrameRate", "Access denied error"},
    {"/getSystemSettings", "\"picture\"", "Access denied"},
    {"/power/getPowerState", "", "Denied method call \\\"getPowerState\\\" for category \\\"/power\\\""},
    {"/getARCState", "", "Denied method call \\\"getARCState\\\" for category \\\"/\\\""},
};

static bool ends_with(const char* address, const char* end) {
  size_t length = strlen(address), rest = strlen(end);
  return length > rest && !strcmp(address + length - rest, end);
}

static bool refuse(unsigned long call, const char* address, const char* payload) {
  for (size_t at = 0; at < sizeof refusals / sizeof *refusals; at++) {
    if (ends_with(address, refusals[at].end) && strstr(payload, refusals[at].word)) {
      char text[512];
      snprintf(text, sizeof text, "{\"returnValue\":false,\"errorCode\":-1,\"errorText\":\"%s\"}", refusals[at].reason);
      answer(call, text);
      return true;
    }
  }
  return false;
}

// What a TV says right away. Whoever has subscribed hears more of it later, from the pipe. $APP stands for who asks.
static void answer_from_file(unsigned long call, const char* address) {
  char line[4096];
  FILE* file = fopen("/code/answers.txt", "r");
  while (file && fgets(line, sizeof line, file)) {
    line[strcspn(line, "\n")] = 0;
    char* payload = strchr(line, ' ');
    if (!payload) {
      continue;
    }

    *payload++ = 0;
    if (!ends_with(address, line) || !strchr("/.", address[strlen(address) - strlen(line) - 1])) {
      continue;
    }

    char text[sizeof line + 256];
    char* name = strstr(payload, "$APP");
    const char* app = getenv("FLUTTER_APP_ID");
    snprintf(text, sizeof text, "%.*s%s%s", (int)(name ? name - payload : (long)strlen(payload)), payload, name && app ? app : "",
             name ? name + strlen("$APP") : "");
    answer(call, text);
    break;
  }
  if (file) {
    fclose(file);
  }
}

static void* read_pipe(void* data) {
  char line[4096];
  for (;;) {
    FILE* pipe = fopen("/run/luna", "r");
    if (!pipe) {
      return NULL;
    }

    while (fgets(line, sizeof line, pipe)) {
      line[strcspn(line, "\n")] = 0;
      char* payload = strchr(line, ' ');
      if (!payload) {
        continue;
      }

      *payload++ = 0;
      for (unsigned long call = 1; call <= count && call < MOST_CALLS; call++) {
        if (!strcmp(calls[call].method, line)) {
          answer(call, payload);
        }
      }
    }
    fclose(pipe);
  }
}

static bool listen_in(LSHandle* handle, void* context) {
  static pthread_t thread;
  handle->context = context;
  if (!thread) {
    pthread_create(&thread, NULL, read_pipe, NULL);
  }
  return true;
}

bool LSErrorInit(LSError* error) {
  memset(error, 0, sizeof *error);
  return true;
}
void LSErrorFree(LSError* error) {}
bool LSErrorIsSet(LSError* error) { return error && error->code; }
void LSErrorPrint(LSError* error, FILE* file) {}
void LSErrorLogDefault(const char* id, LSError* error) {}

bool LSRegister(const char* name, LSHandle** handle, LSError* error) {
  *handle = calloc(1, sizeof **handle);
  return true;
}
bool LSRegisterApplicationService(const char* name, const char* app, LSHandle** handle, LSError* error) {
  return LSRegister(name, handle, error);
}
bool LSUnregister(LSHandle* handle, LSError* error) { return true; }
bool LSRegisterCategory(LSHandle* handle, const char* category, void* methods, void* signals, void* properties,
                        LSError* error) {
  return true;
}
bool LSCategorySetData(LSHandle* handle, const char* category, void* data, LSError* error) { return true; }
bool LSGmainAttach(LSHandle* handle, void* loop, LSError* error) {
  return listen_in(handle, g_main_loop_get_context(loop));
}
bool LSGmainContextAttach(LSHandle* handle, void* context, LSError* error) { return listen_in(handle, context); }
void* LSGmainGetContext(LSHandle* handle, LSError* error) { return handle->context; }

bool LSCallFromApplication(LSHandle* handle, const char* address, const char* payload, const char* app,
                           Listener listener, void* data, unsigned long* token, LSError* error) {
  fprintf(stderr, "[bus] <- %s %s\n", address, payload);
  if (count + 1 >= MOST_CALLS) {
    return false;
  }

  unsigned long call = ++count;
  calls[call].handle = handle;
  calls[call].listener = listener;
  calls[call].data = data;
  calls[call].method = strdup(strrchr(address, '/') + 1);
  if (token) {
    *token = call;
  }

  if (!strcmp(calls[call].method, "registerServerStatus")) {
    char text[512];
    const char* name = strstr(payload, "\"serviceName\":\"");
    name = name ? name + strlen("\"serviceName\":\"") : "";
    snprintf(text, sizeof text, "{\"returnValue\":true,\"connected\":true,\"serviceName\":\"%.*s\"}",
             (int)strcspn(name, "\""), name);
    answer(call, text);
  }
  if (!strcmp(calls[call].method, "registerNativeApp")) {
    answer(call, "{\"returnValue\":true,\"subscribed\":true,\"event\":\"registered\",\"message\":\"registered\"}");
  }
  if (!refuse(call, address, payload)) {
    answer_from_file(call, address);
  }
  return true;
}
bool LSCallFromApplicationOneReply(LSHandle* handle, const char* address, const char* payload, const char* app,
                                   Listener listener, void* data, unsigned long* token, LSError* error) {
  return LSCallFromApplication(handle, address, payload, app, listener, data, token, error);
}
bool LSCallCancel(LSHandle* handle, unsigned long call, LSError* error) {
  if (call < MOST_CALLS) {
    calls[call].listener = NULL;
  }
  return true;
}
bool LSCallSetTimeout(LSHandle* handle, unsigned long call, int milliseconds, LSError* error) { return true; }
bool LSCallCancelNotificationAdd(LSHandle* handle, void* listener, void* data, LSError* error) { return true; }
bool LSCallCancelNotificationRemove(LSHandle* handle, void* listener, void* data, LSError* error) { return true; }

void LSMessageRef(LSMessage* message) { message->uses++; }
void LSMessageUnref(LSMessage* message) {
  if (--message->uses == 0) {
    free(message->payload);
    free(message);
  }
}
const char* LSMessageGetPayload(LSMessage* message) { return message->payload; }
const char* LSMessageGetKind(LSMessage* message) { return "/"; }
bool LSMessageIsSubscription(LSMessage* message) { return false; }
bool LSMessageIsHubErrorMessage(LSMessage* message) { return false; }
unsigned long LSMessageGetToken(LSMessage* message) { return message->token; }
unsigned long LSMessageGetResponseToken(LSMessage* message) { return message->token; }
bool LSMessageRespond(LSMessage* message, const char* payload, LSError* error) { return true; }

// Only a service needs these, or an app that talks for another. They have to be there for the program to start.
#define NEVER(name) \
  void name(void) { \
    fprintf(stderr, "[bus] " #name " is not pretended\n"); \
    abort(); \
  }
NEVER(LSCallProxyFromApplication)
NEVER(LSCallProxyFromApplicationOneReply)
NEVER(LSMessageAccessPayload)
NEVER(LSMessageGetApplicationID)
NEVER(LSMessageGetCategory)
NEVER(LSMessageGetMethod)
NEVER(LSMessageGetSender)
NEVER(LSMessageGetSenderExePath)
NEVER(LSMessageGetSenderGid)
NEVER(LSMessageGetSenderPid)
NEVER(LSMessageGetSenderProcessInfo)
NEVER(LSMessageGetSenderServiceName)
NEVER(LSMessageGetSenderTrustLevel)
NEVER(LSMessageGetSenderUid)
NEVER(LSMessageGetUniqueToken)
NEVER(LSMessagePrint)
NEVER(LSMessageRespondWithPayload)
NEVER(LSPayloadAttachFd)
NEVER(LSPayloadFree)
NEVER(LSPayloadFromData)
NEVER(LSPayloadFromJson)
NEVER(LSPayloadFromJValue)
NEVER(LSPayloadGetData)
NEVER(LSPayloadGetDataType)
NEVER(LSPayloadGetFd)
NEVER(LSPayloadGetJson)
NEVER(LSPayloadGetJValue)
NEVER(LSSignalCall)
