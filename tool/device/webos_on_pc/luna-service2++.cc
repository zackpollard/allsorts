// The C++ side of the bus comes from webOS OSE. What it needs of LG's JSON library is a type.
#include <luna-service2/lunaservice.h>

#include <cstdio>

#include "call.cpp"

// Only for services that others subscribe to.
#define NEVER(name) \
  extern "C" void* name(void* self) { \
    fprintf(stderr, "[bus] " #name " is not pretended\n"); \
    return self; \
  }
NEVER(_ZN2LS17SubscriptionPoint18subscriberCancelCBEP8LSHandlePKcPv)
NEVER(_ZN2LS17SubscriptionPoint9subscribeERNS_7MessageE)
NEVER(_ZN2LS17SubscriptionPoint4postEPKc)
NEVER(_ZN2LS17SubscriptionPoint9cleanItemEPNS0_16SubscriptionItemE)
