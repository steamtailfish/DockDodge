#import "Sources/DDAppDelegate.h"
#import "Sources/DDDock.h"
#import <ServiceManagement/ServiceManagement.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "--status")) {
            printf("login=%ld API=%d\n", (long)SMAppService.mainAppService.status, loadAPI());
            return 0;
        }
        NSApplication *application = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) DDAppDelegate *delegate = [DDAppDelegate new];
        application.delegate = delegate;
        [application run];
        return 0;
    }
}
