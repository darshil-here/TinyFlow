// Use the shell suite's test defaults, app stubs and offscreen window.
#define main settings_shell_test_main
#import "settings-shell.m"
#undef main

static double median_ms(void (^action)(int)) {
    double samples[7];
    for (int i = 0; i < 7; i++) @autoreleasepool {
        double start = CACurrentMediaTime();
        action(i);
        [gSettings.window.contentView layoutSubtreeIfNeeded];
        samples[i] = (CACurrentMediaTime() - start) * 1000;
    }
    qsort_b(samples, 7, sizeof(double), ^int(const void *a, const void *b) {
        double x = *(const double *)a, y = *(const double *)b;
        return (x > y) - (x < y);
    });
    return samples[3];
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    @autoreleasepool {
        [NSApplication sharedApplication];
        method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(makeKeyAndOrderFront:)),
                                (IMP)test_noop_make_key);
        method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(isVisible)),
                                (IMP)test_settings_is_visible);
        method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(activate)),
                                (IMP)test_noop_activate);
        NSURL *root = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        tf_history_set_storage_directory([root URLByAppendingPathComponent:NSUUID.UUID.UUIDString]);
        reset_env();
        tf_show_settings();
        [gSettings selectPageWithId:@"history"];
        TFSettingsHistoryPage *page = (id)[gSettings pageWithId:@"history"];
        for (NSNumber *size in @[@4096, @262144]) @autoreleasepool {
            [gEntries removeAllObjects];
            for (int i = 0; i < 200; i++) {
                TFHistoryEntry *entry = [TFHistoryEntry new];
                entry.text = [[NSString stringWithFormat:@"Entry %d. ", i]
                    stringByPaddingToLength:size.unsignedIntegerValue withString:@"The quick brown fox jumps over the lazy dog. " startingAtIndex:0];
                [gEntries addObject:entry];
            }
            page.selectedEntryId = gEntries.firstObject.entryId;
            [page refreshPage];
            [gSettings.window.contentView layoutSubtreeIfNeeded];
            check(page.historyTable.numberOfRows == 200 && page.detailTextView.string.length == size.unsignedIntegerValue,
                  "History benchmark must show the full fixture.");
            double refresh = median_ms(^(int i) { [page refreshPage]; });
            double select = median_ms(^(int i) {
                NSUInteger row = i % 2 ? 0 : 199;
                [page.historyTable selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
                check([page.detailTextView.string isEqualToString:gEntries[row].text], "Selection must update detail.");
            });
            printf("200 x %d KiB  refresh %.3f ms  select %.3f ms\n", size.intValue / 1024, refresh, select);
        }
    }
    return 0;
}
