#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>

#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

/*
 * Permission-free mocked tests for native/hotkey.m covering:
 * - Readiness distinction: DISABLED vs ACTIVE vs PERMISSION_DENIED vs UNAVAILABLE
 * - Preflight-gated tap creation (never calls CGEventTapCreate or prompts when denied)
 * - Retry recovery from unavailable/disabled tap without prompting
 * - Generation-guarded async teardown so a stale timeout/user-disable event
 *   cannot tear down a newly installed healthy tap
 * - Listen-only option & minimal event mask invariant (FlagsChanged | KeyDown)
 * - Release of flags and second Fn attempt through the real event-tap callback
 *
 * Never touches TCC, real CGEventTap, keyboard input, audio, or clipboard.
 */

typedef struct MockTap {
    int enabled;
    int invalidated;
    int retain_count;
} MockTap;

typedef struct MockSource {
    int attached;
    int retain_count;
} MockSource;

typedef struct MockEvent {
    int64_t keycode;
    uint64_t flags;
} MockEvent;

static bool gMockPreflight = false;
static bool gMockRequestResult = false;
static bool gMockCreateSucceeds = true;
static bool gMockSourceSucceeds = true;
static bool gMockEnableSucceeds = true;

static int gPreflightCalls = 0;
static int gRequestCalls = 0;
static int gCreateCalls = 0;
static CGEventTapOptions gLastTapOptions = (CGEventTapOptions)0xFFFF;
static CGEventMask gLastTapMask = 0;
static CGEventTapCallBack gLastTapCallback = NULL;
static void *gLastTapUserInfo = NULL;
static int gSourceCreateCalls = 0;
static int gSourceAddCalls = 0;
static int gSourceRemoveCalls = 0;
static int gEnableCalls = 0;
static int gInvalidateCalls = 0;
static int gLastMockTapEnabled = 0;
static MockTap *gActiveMockTap = NULL;
static MockSource *gActiveMockSource = NULL;

static uint32_t gActions[16];
static int gActionCount = 0;
static int gStatusNotifyCount = 0;

static bool mock_preflight(void) {
    gPreflightCalls++;
    return gMockPreflight;
}

static bool mock_request(void) {
    gRequestCalls++;
    return gMockRequestResult;
}

static CFMachPortRef mock_tap_create(CGEventTapLocation tap,
                                     CGEventTapPlacement place,
                                     CGEventTapOptions options,
                                     CGEventMask eventsOfInterest,
                                     CGEventTapCallBack callback,
                                     void *userInfo) {
    (void)tap;
    (void)place;
    gCreateCalls++;
    gLastTapOptions = options;
    gLastTapMask = eventsOfInterest;
    gLastTapCallback = callback;
    gLastTapUserInfo = userInfo;
    if (!gMockCreateSucceeds) {
        return NULL;
    }
    MockTap *mt = (MockTap *)calloc(1, sizeof(MockTap));
    mt->retain_count = 1;
    gActiveMockTap = mt;
    return (CFMachPortRef)mt;
}

static CFRunLoopSourceRef mock_create_source(CFAllocatorRef allocator,
                                             CFMachPortRef port,
                                             CFIndex order) {
    (void)allocator;
    (void)port;
    (void)order;
    gSourceCreateCalls++;
    if (!gMockSourceSucceeds) {
        return NULL;
    }
    MockSource *ms = (MockSource *)calloc(1, sizeof(MockSource));
    ms->retain_count = 1;
    gActiveMockSource = ms;
    return (CFRunLoopSourceRef)ms;
}

static void mock_runloop_add_source(CFRunLoopRef rl, CFRunLoopSourceRef source, CFRunLoopMode mode) {
    (void)rl;
    (void)mode;
    gSourceAddCalls++;
    if (source != NULL) {
        ((MockSource *)source)->attached = 1;
    }
}

static void mock_runloop_remove_source(CFRunLoopRef rl, CFRunLoopSourceRef source, CFRunLoopMode mode) {
    (void)rl;
    (void)mode;
    gSourceRemoveCalls++;
    if (source != NULL) {
        ((MockSource *)source)->attached = 0;
    }
}

static void mock_tap_enable(CFMachPortRef tap, bool enable) {
    gEnableCalls++;
    if (tap == NULL) {
        return;
    }
    MockTap *mt = (MockTap *)tap;
    if (enable && gMockEnableSucceeds && !mt->invalidated) {
        mt->enabled = 1;
    } else if (!enable) {
        mt->enabled = 0;
    }
    gLastMockTapEnabled = mt->enabled;
}

static bool mock_tap_is_enabled(CFMachPortRef tap) {
    if (tap == NULL) {
        return false;
    }
    MockTap *mt = (MockTap *)tap;
    return (mt->enabled != 0 && mt->invalidated == 0);
}

static void mock_port_invalidate(CFMachPortRef port) {
    gInvalidateCalls++;
    if (port == NULL) {
        return;
    }
    MockTap *mt = (MockTap *)port;
    mt->invalidated = 1;
    mt->enabled = 0;
}

static void mock_cf_release(CFTypeRef obj) {
    if (obj == NULL) {
        return;
    }
    if ((const void *)obj == (const void *)gActiveMockTap) {
        gActiveMockTap = NULL;
    } else if ((const void *)obj == (const void *)gActiveMockSource) {
        gActiveMockSource = NULL;
    }
    free((void *)obj);
}

static int64_t mock_get_int_field(CGEventRef event, CGEventField field) {
    if (event == NULL || field != kCGKeyboardEventKeycode) {
        return 0;
    }
    return ((const MockEvent *)event)->keycode;
}

static CGEventFlags mock_get_flags(CGEventRef event) {
    if (event == NULL) {
        return 0;
    }
    return (CGEventFlags)((const MockEvent *)event)->flags;
}

static void on_action(uint32_t action) {
    if (gActionCount < (int)(sizeof(gActions) / sizeof(gActions[0]))) {
        gActions[gActionCount++] = action;
    }
}

static void on_status(void) {
    gStatusNotifyCount++;
}

#define CGPreflightListenEventAccess mock_preflight
#define CGRequestListenEventAccess mock_request
#define CGEventTapCreate mock_tap_create
#define CFMachPortCreateRunLoopSource mock_create_source
#define CFRunLoopAddSource mock_runloop_add_source
#define CFRunLoopRemoveSource mock_runloop_remove_source
#define CGEventTapEnable mock_tap_enable
#define CGEventTapIsEnabled mock_tap_is_enabled
#define CFMachPortInvalidate mock_port_invalidate
#define CFRelease mock_cf_release
#define CGEventGetIntegerValueField mock_get_int_field
#define CGEventGetFlags mock_get_flags

#import "../native/hotkey.m"

#undef CGEventGetFlags
#undef CGEventGetIntegerValueField
#undef CFRelease
#undef CFMachPortInvalidate
#undef CGEventTapIsEnabled
#undef CGEventTapEnable
#undef CFRunLoopRemoveSource
#undef CFRunLoopAddSource
#undef CFMachPortCreateRunLoopSource
#undef CGEventTapCreate
#undef CGRequestListenEventAccess
#undef CGPreflightListenEventAccess

static void check(bool condition, const char *label) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", label);
        exit(EXIT_FAILURE);
    }
}

static void drain_main_queue(void) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
}

static void reset_mocks(void) {
    tf_fn_tap_shutdown();
    drain_main_queue();
    gMockPreflight = false;
    gMockRequestResult = false;
    gMockCreateSucceeds = true;
    gMockSourceSucceeds = true;
    gMockEnableSucceeds = true;
    gPreflightCalls = 0;
    gRequestCalls = 0;
    gCreateCalls = 0;
    gLastTapOptions = (CGEventTapOptions)0xFFFF;
    gLastTapMask = 0;
    gLastTapCallback = NULL;
    gLastTapUserInfo = NULL;
    gSourceCreateCalls = 0;
    gSourceAddCalls = 0;
    gSourceRemoveCalls = 0;
    gEnableCalls = 0;
    gInvalidateCalls = 0;
    gLastMockTapEnabled = 0;
    gActionCount = 0;
    gStatusNotifyCount = 0;
    tf_fn_tap_configure(on_action, on_status);
    tf_fn_tap_set_trigger(TF_DICTATION_KEY_RIGHT_OPTION, 0);
}

static void test_disabled_and_denied_states(void) {
    reset_mocks();
    check(tf_fn_tap_status() == TF_FN_TAP_DISABLED, "Default status must be DISABLED.");
    check(tf_fn_tap_is_active() == 0, "Default tap must be inactive.");
    check(tf_fn_tap_retry() == 0, "Retry while disabled must return 0.");
    check(gPreflightCalls == 0 && gCreateCalls == 0 && gRequestCalls == 0,
          "Disabled state/retry must not probe preflight, prompt, or create tap.");

    /* Denied preflight (covers both never-granted and stale cdhash mismatch). */
    gMockPreflight = false;
    check(tf_fn_tap_set_enabled(1) == 0, "Enable while denied must return 0.");
    check(tf_fn_tap_status() == TF_FN_TAP_PERMISSION_DENIED,
          "Denied preflight must report TF_FN_TAP_PERMISSION_DENIED.");
    check(tf_fn_tap_is_active() == 0, "Tap must be inactive when denied.");
    check(gCreateCalls == 0 && gRequestCalls == 0,
          "Denied preflight must never call CGEventTapCreate or prompt.");

    /* Retry while denied stays denied and never prompts. */
    check(tf_fn_tap_retry() == 0, "Retry while denied must return 0.");
    check(tf_fn_tap_status() == TF_FN_TAP_PERMISSION_DENIED,
          "Retry while denied must keep TF_FN_TAP_PERMISSION_DENIED.");
    check(gCreateCalls == 0 && gRequestCalls == 0,
          "Retry while denied must never create tap or prompt.");
}

static void test_granted_but_unavailable_and_retry(void) {
    /* 1. CGEventTapCreate returns NULL despite preflight granted. */
    reset_mocks();
    gMockPreflight = true;
    gMockCreateSucceeds = false;
    check(tf_fn_tap_set_enabled(1) == 0, "Enable must return 0 when CGEventTapCreate fails.");
    check(gCreateCalls == 1, "Granted preflight must attempt CGEventTapCreate.");
    check(tf_fn_tap_status() == TF_FN_TAP_UNAVAILABLE,
          "Granted preflight with NULL tap must report TF_FN_TAP_UNAVAILABLE.");
    check(tf_fn_tap_is_active() == 0, "Tap must be inactive when creation fails.");

    /* Retry once creation succeeds transitions to ACTIVE with listen-only invariant. */
    gMockCreateSucceeds = true;
    check(tf_fn_tap_retry() == 1, "Retry must succeed once CGEventTapCreate succeeds.");
    check(tf_fn_tap_status() == TF_FN_TAP_ACTIVE, "Status must be TF_FN_TAP_ACTIVE.");
    check(tf_fn_tap_is_active() == 1, "Tap must be active.");
    check(gLastTapOptions == kCGEventTapOptionListenOnly,
          "Tap must use kCGEventTapOptionListenOnly.");
    check(gLastTapMask == (CGEventMaskBit(kCGEventFlagsChanged) | CGEventMaskBit(kCGEventKeyDown)),
          "Tap mask must be strictly FlagsChanged | KeyDown.");

    /* 2. Source creation failure cleans up tap and reports UNAVAILABLE. */
    reset_mocks();
    gMockPreflight = true;
    gMockSourceSucceeds = false;
    check(tf_fn_tap_set_enabled(1) == 0, "Enable must return 0 when runloop source fails.");
    check(gInvalidateCalls == 1, "Failed source creation must invalidate tap.");
    check(tf_fn_tap_status() == TF_FN_TAP_UNAVAILABLE,
          "Failed source creation must report TF_FN_TAP_UNAVAILABLE.");

    /* 3. Enable failure tears down tap and reports UNAVAILABLE. */
    reset_mocks();
    gMockPreflight = true;
    gMockEnableSucceeds = false;
    check(tf_fn_tap_set_enabled(1) == 0, "Enable must return 0 when tap fails to enable.");
    check(gSourceRemoveCalls == 1 && gInvalidateCalls == 1,
          "Failed enable must remove runloop source and invalidate tap.");
    check(tf_fn_tap_status() == TF_FN_TAP_UNAVAILABLE,
          "Failed enable must report TF_FN_TAP_UNAVAILABLE.");
}

static void test_stale_timeout_teardown_cannot_kill_new_tap(void) {
    reset_mocks();
    gMockPreflight = true;
    check(tf_fn_tap_set_enabled(1) == 1, "Initial tap must activate.");
    CGEventTapCallBack cb = gLastTapCallback;
    check(cb != NULL, "Callback must be captured.");
    int dummyProxy = 0;
    MockEvent dummyEvent = { 0, 0 };
    CGEventTapProxy proxy = (CGEventTapProxy)&dummyProxy;
    CGEventRef sentinelEvent = (CGEventRef)&dummyEvent;

    /* Start a hold, then simulate timeout where re-enable fails. */
    MockEvent fnDown = { kVK_RightOption, kCGEventFlagMaskAlternate };
    CGEventRef ret = cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnDown, gLastTapUserInfo);
    check(ret == (CGEventRef)&fnDown, "Callback must return event unmodified.");
    check(gActionCount == 1 && gActions[0] == TF_FN_ACTION_HOLD_START,
          "Fn down must emit HOLD_START.");

    gActiveMockTap->enabled = 0;
    gMockEnableSucceeds = false;
    cb(proxy, kCGEventTapDisabledByTimeout, sentinelEvent, gLastTapUserInfo);
    check(gActionCount == 2 && gActions[1] == TF_FN_ACTION_CANCEL,
          "Timeout must emit CANCEL for active hold.");

    /* Before the async teardown block drains, retry installs a healthy NEW tap. */
    gMockEnableSucceeds = true;
    check(tf_fn_tap_retry() == 1, "Retry must replace broken tap with healthy tap.");
    check(tf_fn_tap_status() == TF_FN_TAP_ACTIVE, "New tap must be active before drain.");

    /* Draining the stale async teardown block must NOT tear down the new tap! */
    int notifyBeforeDrain = gStatusNotifyCount;
    drain_main_queue();
    check(tf_fn_tap_status() == TF_FN_TAP_ACTIVE && tf_fn_tap_is_active() == 1,
          "Stale timeout teardown must not tear down the newer healthy tap.");
    check(gStatusNotifyCount == notifyBeforeDrain,
          "Stale timeout teardown must not emit spurious status notification.");

    /* Second hold + release after recovery works cleanly. */
    MockEvent fnUp = { kVK_RightOption, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnUp, gLastTapUserInfo);
    check(gActionCount == 2, "Unpaired Fn release after timeout must emit no action.");
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnUp, gLastTapUserInfo);
    check(gActionCount == 4 &&
          gActions[2] == TF_FN_ACTION_HOLD_START &&
          gActions[3] == TF_FN_ACTION_HOLD_END,
          "Second Fn hold and release after timeout recovery must succeed.");

    /* Also verify when retry creates a brand-new tap after preflight briefly drops. */
    int createsBefore = gCreateCalls;
    gActiveMockTap->enabled = 0;
    gMockEnableSucceeds = false;
    cb(proxy, kCGEventTapDisabledByTimeout, sentinelEvent, gLastTapUserInfo);
    gMockPreflight = false;
    check(tf_fn_tap_retry() == 0, "Retry while preflight dropped must tear down and return 0.");
    gMockPreflight = true;
    gMockEnableSucceeds = true;
    check(tf_fn_tap_retry() == 1 && gCreateCalls == createsBefore + 1,
          "Retry after preflight returns must create a fresh tap.");
    drain_main_queue();
    check(tf_fn_tap_status() == TF_FN_TAP_ACTIVE && tf_fn_tap_is_active() == 1,
          "Stale timeout teardown must not tear down the freshly created replacement tap.");
}

static void test_user_disabled_status_distinction(void) {
    reset_mocks();
    gMockPreflight = true;
    check(tf_fn_tap_set_enabled(1) == 1, "Initial tap must activate.");
    CGEventTapCallBack cb = gLastTapCallback;
    int dummyProxy = 0;
    MockEvent dummyEvent = { 0, 0 };
    CGEventTapProxy proxy = (CGEventTapProxy)&dummyProxy;
    CGEventRef sentinelEvent = (CGEventRef)&dummyEvent;

    /* Case 1: Disabled by user input while preflight is STILL granted -> UNAVAILABLE. */
    MockEvent fnDown = { kVK_RightOption, kCGEventFlagMaskAlternate };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnDown, gLastTapUserInfo);
    gActiveMockTap->enabled = 0;
    cb(proxy, kCGEventTapDisabledByUserInput, sentinelEvent, gLastTapUserInfo);
    drain_main_queue();
    check(gActionCount == 2 && gActions[1] == TF_FN_ACTION_CANCEL,
          "User-disabled tap must cancel active hold.");
    check(tf_fn_tap_status() == TF_FN_TAP_UNAVAILABLE,
          "User-disabled tap with preflight granted must report TF_FN_TAP_UNAVAILABLE.");
    check(gStatusNotifyCount == 1, "User-disabled tap must notify status observer.");

    /* Case 2: Re-enabled cleanly via retry. */
    check(tf_fn_tap_retry() == 1, "Retry must re-enable tap when preflight granted.");
    check(tf_fn_tap_status() == TF_FN_TAP_ACTIVE, "Status must return to ACTIVE.");

    /* Case 3: Disabled by user input after permission revoked -> PERMISSION_DENIED. */
    gMockPreflight = false;
    gActiveMockTap->enabled = 0;
    cb(proxy, kCGEventTapDisabledByUserInput, sentinelEvent, gLastTapUserInfo);
    drain_main_queue();
    check(tf_fn_tap_status() == TF_FN_TAP_PERMISSION_DENIED,
          "User-disabled tap after preflight revoked must report PERMISSION_DENIED.");
    check(gInvalidateCalls >= 1, "Revoked permission teardown must invalidate tap.");
}


static void test_trigger_configuration_double_tap_and_escape(void) {
    reset_mocks();
    gMockPreflight = true;
    tf_fn_tap_set_trigger(TF_DICTATION_KEY_RIGHT_OPTION, 1);
    check(tf_fn_tap_set_enabled(1) == 1, "Configured Right Option tap must activate.");
    CGEventTapCallBack cb = gLastTapCallback;
    check(cb != NULL, "Callback must be captured.");
    int dummyProxy = 0;
    CGEventTapProxy proxy = (CGEventTapProxy)&dummyProxy;

    MockEvent leftDown = { kVK_Option, kCGEventFlagMaskAlternate };
    MockEvent leftUp = { kVK_Option, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftUp, gLastTapUserInfo);
    check(gActionCount == 0, "Left Option must not fire when Right Option is configured.");

    MockEvent rightDown = { kVK_RightOption, kCGEventFlagMaskAlternate };
    MockEvent rightUp = { kVK_RightOption, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightUp, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightUp, gLastTapUserInfo);
    check(gActionCount == 4 &&
          gActions[0] == TF_FN_ACTION_HOLD_START &&
          gActions[1] == TF_FN_ACTION_HOLD_END &&
          gActions[2] == TF_FN_ACTION_HOLD_START &&
          gActions[3] == TF_FN_ACTION_TOGGLE,
          "Double-tap through callback must emit HOLD_START/HOLD_END then TOGGLE.");

    MockEvent escDown = { kVK_Escape, 0 };
    cb(proxy, kCGEventKeyDown, (CGEventRef)&escDown, gLastTapUserInfo);
    check(gActionCount == 5 && gActions[4] == TF_FN_ACTION_ESCAPE,
          "Escape key down through callback must emit ESCAPE.");

    /* Reconfiguring trigger resets gesture and cancels an active hold. */
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightDown, gLastTapUserInfo);
    int before = gActionCount;
    tf_fn_tap_set_trigger(TF_DICTATION_KEY_LEFT_OPTION, 1);
    check(gActionCount == before + 1 && gActions[before] == TF_FN_ACTION_CANCEL,
          "Changing trigger while held must cancel the active hold.");
    int afterCancel = gActionCount;
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightUp, gLastTapUserInfo);
    check(gActionCount == afterCancel, "Old trigger release after reconfigure emits no action.");
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftUp, gLastTapUserInfo);
    check(gActionCount == afterCancel + 2 &&
          gActions[afterCancel] == TF_FN_ACTION_HOLD_START &&
          gActions[afterCancel + 1] == TF_FN_ACTION_HOLD_END,
          "Reconfigured Left Option trigger must work immediately.");
}


static void test_default_trigger_is_right_option_double_tap(void) {
    reset_mocks();
    tf_fn_tap_shutdown();
    tf_fn_tap_configure(on_action, on_status);
    gMockPreflight = true;
    check(tf_fn_tap_set_enabled(1) == 1, "Default tap must activate with preflight granted.");
    CGEventTapCallBack cb = gLastTapCallback;
    int dummyProxy = 0;
    CGEventTapProxy proxy = (CGEventTapProxy)&dummyProxy;
    MockEvent rightDown = { kVK_RightOption, kCGEventFlagMaskAlternate };
    MockEvent rightUp = { kVK_RightOption, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightUp, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightUp, gLastTapUserInfo);
    check(gActionCount == 4 &&
          gActions[0] == TF_FN_ACTION_HOLD_START &&
          gActions[1] == TF_FN_ACTION_HOLD_END &&
          gActions[2] == TF_FN_ACTION_HOLD_START &&
          gActions[3] == TF_FN_ACTION_TOGGLE,
          "Default controller must use Right Option with double-tap ON.");
}

static void test_shortcut_family_side_mode_live_configuration(void) {
    reset_mocks();
    gMockPreflight = true;
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_COMMAND, TF_SHORTCUT_SIDE_EITHER,
                           TF_SHORTCUT_MODE_DOUBLE_TAP);
    check(tf_fn_tap_set_enabled(1) == 1, "Either Command Double-tap tap must activate.");
    CGEventTapCallBack cb = gLastTapCallback;
    check(cb != NULL, "Callback must be captured.");
    int dummyProxy = 0;
    CGEventTapProxy proxy = (CGEventTapProxy)&dummyProxy;
    int createsBefore = gCreateCalls;

    MockEvent optDown = { kVK_RightOption, kCGEventFlagMaskAlternate };
    MockEvent optUp = { kVK_RightOption, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&optDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&optUp, gLastTapUserInfo);
    check(gActionCount == 0, "Either Command ignores Option.");

    MockEvent leftCmdDown = { kVK_Command, kCGEventFlagMaskCommand };
    MockEvent leftCmdUp = { kVK_Command, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftCmdDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftCmdUp, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftCmdDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftCmdUp, gLastTapUserInfo);
    check(gActionCount == 1 && gActions[0] == TF_FN_ACTION_TOGGLE,
          "Left Command double-tap toggles in Double-tap mode.");

    MockEvent rightCmdDown = { kVK_RightCommand, kCGEventFlagMaskCommand };
    MockEvent rightCmdUp = { kVK_RightCommand, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightCmdDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightCmdUp, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightCmdDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightCmdUp, gLastTapUserInfo);
    check(gActionCount == 2 && gActions[1] == TF_FN_ACTION_TOGGLE,
          "Right Command double-tap also toggles for Either side.");

    MockEvent escDown = { kVK_Escape, 0 };
    cb(proxy, kCGEventKeyDown, (CGEventRef)&escDown, gLastTapUserInfo);
    check(gActionCount == 3 && gActions[2] == TF_FN_ACTION_ESCAPE,
          "Escape still emits ESCAPE after reconfigure.");

    /* Live reconfiguration while held cancels active hold without reinstalling tap. */
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_OPTION, TF_SHORTCUT_SIDE_RIGHT,
                           TF_SHORTCUT_MODE_HOLD);
    MockEvent rightOptDown = { kVK_RightOption, kCGEventFlagMaskAlternate };
    MockEvent rightOptUp = { kVK_RightOption, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightOptDown, gLastTapUserInfo);
    check(gActionCount == 4 && gActions[3] == TF_FN_ACTION_HOLD_START,
          "Hold mode starts hold on Right Option.");
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_SHIFT, TF_SHORTCUT_SIDE_LEFT,
                           TF_SHORTCUT_MODE_HOLD_OR_DOUBLE_TAP);
    check(gActionCount == 5 && gActions[4] == TF_FN_ACTION_CANCEL,
          "Live shortcut change while held cancels active hold.");
    int afterCancel = gActionCount;
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightOptUp, gLastTapUserInfo);
    check(gActionCount == afterCancel, "Old trigger release after live change emits no action.");
    MockEvent leftShiftDown = { kVK_Shift, kCGEventFlagMaskShift };
    MockEvent leftShiftUp = { kVK_Shift, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftShiftDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftShiftUp, gLastTapUserInfo);
    check(gActionCount == afterCancel + 2 &&
          gActions[afterCancel] == TF_FN_ACTION_HOLD_START &&
          gActions[afterCancel + 1] == TF_FN_ACTION_HOLD_END,
          "New Left Shift trigger works live after reconfigure.");
    check(gCreateCalls == createsBefore,
          "Live shortcut changes must not recreate the event tap.");

    /* Fn single key with side forced to Either. */
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_FN, TF_SHORTCUT_SIDE_RIGHT,
                           TF_SHORTCUT_MODE_DOUBLE_TAP);
    int fnStart = gActionCount;
    MockEvent fnDown = { kVK_Function, kCGEventFlagMaskSecondaryFn };
    MockEvent fnUp = { kVK_Function, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnUp, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&fnUp, gLastTapUserInfo);
    check(gActionCount == fnStart + 1 && gActions[fnStart] == TF_FN_ACTION_TOGGLE,
          "Fn double-tap works even when stored side is Right.");

    /* Off disables status and ignores trigger events. */
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_OFF, TF_SHORTCUT_SIDE_EITHER,
                           TF_SHORTCUT_MODE_HOLD);
    check(tf_fn_tap_status() == TF_FN_TAP_DISABLED,
          "Off shortcut must report tap status DISABLED.");
    int offStart = gActionCount;
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightOptDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&rightOptUp, gLastTapUserInfo);
    check(gActionCount == offStart, "Off ignores trigger events.");
}

static void test_mode_semantics_through_callback(void) {
    reset_mocks();
    gMockPreflight = true;
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_OPTION, TF_SHORTCUT_SIDE_RIGHT,
                           TF_SHORTCUT_MODE_HOLD);
    check(tf_fn_tap_set_enabled(1) == 1, "Hold mode tap must activate.");
    CGEventTapCallBack cb = gLastTapCallback;
    int dummyProxy = 0;
    CGEventTapProxy proxy = (CGEventTapProxy)&dummyProxy;
    MockEvent down = { kVK_RightOption, kCGEventFlagMaskAlternate };
    MockEvent up = { kVK_RightOption, 0 };

    /* Hold-only: quick double tap only produces hold start/end pairs, never TOGGLE. */
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    check(gActionCount == 4 &&
          gActions[0] == TF_FN_ACTION_HOLD_START &&
          gActions[1] == TF_FN_ACTION_HOLD_END &&
          gActions[2] == TF_FN_ACTION_HOLD_START &&
          gActions[3] == TF_FN_ACTION_HOLD_END,
          "Hold mode quick double tap must not toggle.");

    /* Double-tap-only: holding emits nothing; quick double-tap emits TOGGLE only. */
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_OPTION, TF_SHORTCUT_SIDE_RIGHT,
                           TF_SHORTCUT_MODE_DOUBLE_TAP);
    int base = gActionCount;
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    usleep(160000);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    check(gActionCount == base, "Double-tap mode holding must not start hold.");
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    check(gActionCount == base + 1 && gActions[base] == TF_FN_ACTION_TOGGLE,
          "Double-tap mode quick double-tap emits TOGGLE only.");
    base = gActionCount;
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    usleep(160000);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    check(gActionCount == base, "Double-tap mode second press held must not toggle or start hold.");

    /* HoldOrDoubleTap with Either side: left and right both work. */
    tf_fn_tap_set_shortcut(TF_SHORTCUT_FAMILY_OPTION, TF_SHORTCUT_SIDE_EITHER,
                           TF_SHORTCUT_MODE_HOLD_OR_DOUBLE_TAP);
    base = gActionCount;
    MockEvent leftDown = { kVK_Option, kCGEventFlagMaskAlternate };
    MockEvent leftUp = { kVK_Option, 0 };
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftDown, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&leftUp, gLastTapUserInfo);
    check(gActionCount == base + 2 &&
          gActions[base] == TF_FN_ACTION_HOLD_START &&
          gActions[base + 1] == TF_FN_ACTION_HOLD_END,
          "Either Option single quick tap is hold start/end.");
    tf_fn_tap_reset_gesture();
    base = gActionCount;
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&down, gLastTapUserInfo);
    cb(proxy, kCGEventFlagsChanged, (CGEventRef)&up, gLastTapUserInfo);
    check(gActionCount == base + 4 &&
          gActions[base + 3] == TF_FN_ACTION_TOGGLE,
          "Either Option right-side double tap toggles.");
}

int main(void) {
    test_disabled_and_denied_states();
    test_granted_but_unavailable_and_retry();
    test_stale_timeout_teardown_cannot_kill_new_tap();
    test_user_disabled_status_distinction();
    test_trigger_configuration_double_tap_and_escape();
    test_default_trigger_is_right_option_double_tap();
    test_shortcut_family_side_mode_live_configuration();
    test_mode_semantics_through_callback();
    tf_fn_tap_shutdown();
    puts("Modifier tap readiness, retry, generation-guard, double-tap, and recovery tests passed.");
    return EXIT_SUCCESS;
}
