#include <TargetConditionals.h>

#if TARGET_OS_SIMULATOR
#error simulator-only compile error
#endif

int simulator_only_compile_error_value(void) { return 42; }
