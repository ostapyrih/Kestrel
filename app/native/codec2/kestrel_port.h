#ifndef KESTREL_CODEC2_PORT_H
#define KESTREL_CODEC2_PORT_H

#ifdef _MSC_VER
#include <malloc.h>
#define C2_THREAD_LOCAL __declspec(thread)
#define C2_STACK_ARRAY(type, name, size) \
  type *name = (type *)_alloca(sizeof(type) * (size))
#define C2_STACK_ROWS(type, name, count, width) \
  type (*name)[width] = (type(*)[width])_alloca(sizeof(type) * (count) * (width))
#else
#define C2_THREAD_LOCAL _Thread_local
#define C2_STACK_ARRAY(type, name, size) type name[size]
#define C2_STACK_ROWS(type, name, count, width) type name[count][width]
#endif

#endif
