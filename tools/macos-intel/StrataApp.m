#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>

@interface StrataApp : NSObject <NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate>
@property NSWindow *window;
@property WKWebView *webView;
@property NSURL *serviceURL;
@property NSURL *runDirectory;
@property NSURL *logURL;
@property NSTask *server;
@property NSPipe *owner;
@property NSTimer *timer;
@end

static NSString *const StrataMTPEnabledKey = @"StrataMTPEnabled";

@implementation StrataApp

- (BOOL)mtpEnabled {
    NSString *override = NSProcessInfo.processInfo.environment[@"STRATA_DESKTOP_MTP"];
    if ([override isEqualToString:@"1"]) return YES;
    if ([override isEqualToString:@"0"]) return NO;
    return [NSUserDefaults.standardUserDefaults boolForKey:StrataMTPEnabledKey];
}

- (void)toggleMTP:(NSMenuItem *)item {
    BOOL enabled = item.state != NSControlStateValueOn;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:StrataMTPEnabledKey];
    item.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"Restart Strata to apply the MTP setting.", nil);
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)showStatus:(NSString *)text {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.alignment = NSTextAlignmentCenter;
    label.font = [NSFont systemFontOfSize:15];
    NSView *view = [[NSView alloc] initWithFrame:NSZeroRect];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [label.widthAnchor constraintLessThanOrEqualToConstant:560],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:24],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:view.trailingAnchor constant:-24],
    ]];
    self.window.contentView = view;
}

- (void)installMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Strata"];
    NSMenuItem *mtpItem = [appMenu addItemWithTitle:NSLocalizedString(@"MTP Speculative Decoding", nil)
                                            action:@selector(toggleMTP:) keyEquivalent:@""];
    mtpItem.target = self;
    mtpItem.state = [self mtpEnabled] ? NSControlStateValueOn : NSControlStateValueOff;
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:NSLocalizedString(@"Quit Strata", nil) action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [menu addItem:appItem];
    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Edit", nil)];
    [editMenu addItemWithTitle:NSLocalizedString(@"Undo", nil) action:@selector(undo:) keyEquivalent:@"z"];
    [editMenu addItemWithTitle:NSLocalizedString(@"Redo", nil) action:@selector(redo:) keyEquivalent:@"Z"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:NSLocalizedString(@"Cut", nil) action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:NSLocalizedString(@"Copy", nil) action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:NSLocalizedString(@"Paste", nil) action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:NSLocalizedString(@"Select All", nil) action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;
    [menu addItem:editItem];
    NSApp.mainMenu = menu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self installMenu];
    self.window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 1080, 760)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                  NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.minSize = NSMakeSize(650, 440);
    self.window.title = @"Strata";
    self.window.releasedWhenClosed = NO;
    [self.window center];
    [self showStatus:NSLocalizedString(@"Starting the local Strata server…", nil)];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activate];
    NSError *error;
    if (![self startServer:&error]) {
        [self showStatus:[NSString stringWithFormat:NSLocalizedString(@"Strata could not start.\n%@", nil), error.localizedDescription]];
    }
}

- (BOOL)startServer:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *home = fm.homeDirectoryForCurrentUser;
    NSURL *resources = NSBundle.mainBundle.resourceURL;
    NSURL *serverState = [home URLByAppendingPathComponent:@"Library/Application Support/GeekAudio/Strata"];
    NSURL *model = [home URLByAppendingPathComponent:@"Library/Caches/GeekAudio/Strata/Qwen4-35B-A3B"];
    NSURL *logs = [home URLByAppendingPathComponent:@"Library/Logs/Strata"];
    self.runDirectory = [fm.temporaryDirectory URLByAppendingPathComponent:
                         [@"strata-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    for (NSURL *folder in @[self.runDirectory, logs, serverState]) {
        if (![fm createDirectoryAtURL:folder withIntermediateDirectories:YES
                          attributes:@{NSFilePosixPermissions: @0700} error:error]) {
            return NO;
        }
    }
    self.logURL = [logs URLByAppendingPathComponent:@"Strata.log"];
    NSFileHandle *log = [NSFileHandle fileHandleForWritingToURL:self.logURL error:nil];
    if (log == nil) {
        if (![fm createFileAtPath:self.logURL.path contents:nil attributes:@{NSFilePosixPermissions: @0600}]) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
                                               userInfo:@{NSFilePathErrorKey: self.logURL.path}];
            return NO;
        }
        log = [NSFileHandle fileHandleForWritingToURL:self.logURL error:error];
        if (log == nil) return NO;
    }
    [log seekToEndOfFile];

    NSURL *config = [self.runDirectory URLByAppendingPathComponent:@"server.json"];
    NSURL *ready = [self.runDirectory URLByAppendingPathComponent:@"ready.json"];
    NSURL *python = [resources URLByAppendingPathComponent:@"python"];
    NSURL *terminal = [resources URLByAppendingPathComponent:@"terminal"];
    NSMutableArray<NSString *> *engineArgs = [@[
        @"--device", @"0", @"--model", [model URLByAppendingPathComponent:@"Qwen4-35B-A3B-Compact.strata"].path,
        @"--ple-gguf", [model URLByAppendingPathComponent:@"Qwen4-35B-A3B-PLE-Q4.gguf"].path,
        @"--max-ctx", @"2048", @"--max-tokens", @"128", @"--ple-io", @"mmap",
    ] mutableCopy];
    NSString *mtpPath = [model URLByAppendingPathComponent:@"Qwen4-35B-A3B-MTP.strata"].path;
    BOOL isDirectory = NO;
    if ([self mtpEnabled]) {
        if ([fm fileExistsAtPath:mtpPath isDirectory:&isDirectory] && !isDirectory &&
            [fm isReadableFileAtPath:mtpPath]) {
            [engineArgs addObjectsFromArray:@[@"--mtp", mtpPath, @"--spec", @"1"]];
        } else {
            const char *message = "MTP draft model unavailable. Starting plain decode.\n";
            [log writeData:[NSData dataWithBytes:message length:strlen(message)]];
        }
    }
    NSDictionary *settings = @{
        @"exe": [resources URLByAppendingPathComponent:@"engine/bin/strata-nvk"].path,
        @"arch": @"qwen4exp_q4_lite",
        @"model_name": @"qwen4-35b-a3b-compact",
        @"tokenizer": [resources URLByAppendingPathComponent:@"tokenizer"].path,
        @"open_browser": @NO,
        @"thinking": @NO,
        @"args": engineArgs,
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:settings options:0 error:error];
    if (json == nil || ![json writeToURL:config options:NSDataWritingAtomic error:error]) return NO;

    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"PYTHONHOME"] = python.path;
    env[@"PYTHONPATH"] = terminal.path;
    env[@"PYTHONNOUSERSITE"] = @"1";
    env[@"PYTHONDONTWRITEBYTECODE"] = @"1";
    env[@"PYTHONUNBUFFERED"] = @"1";

    unsigned char randomBytes[32];
    arc4random_buf(randomBytes, sizeof(randomBytes));
    NSMutableString *key = [NSMutableString stringWithCapacity:64];
    for (size_t index = 0; index < sizeof(randomBytes); index++) {
        [key appendFormat:@"%02x", randomBytes[index]];
    }
    env[@"STRATA_OWNER_ATTEST_KEY"] = key;

    self.owner = [NSPipe pipe];
    self.server = [[NSTask alloc] init];
    self.server.executableURL = [python URLByAppendingPathComponent:@"bin/python3.12"];
    self.server.currentDirectoryURL = serverState;
    self.server.arguments = @[@"-m", @"serve.server", @"--engine", @"strata", @"--config", config.path,
                              @"--host", @"127.0.0.1", @"--port", @"8097", @"--lazy", @"--offline",
                              @"--no-api-key", @"--owner-fd", @"0", @"--ready-file", ready.path];
    self.server.environment = env;
    self.server.standardInput = self.owner;
    self.server.standardOutput = log;
    self.server.standardError = log;
    __weak StrataApp *weakSelf = self;
    self.server.terminationHandler = ^(NSTask *task) {
        dispatch_async(dispatch_get_main_queue(), ^{
            StrataApp *app = weakSelf;
            [app.timer invalidate];
            [app showStatus:[NSString stringWithFormat:
                NSLocalizedString(@"The Strata server exited (%d).\nDetails: %@", nil), task.terminationStatus, app.logURL.path]];
        });
    };
    if (![self.server launchAndReturnError:error]) {
        self.server.terminationHandler = nil;
        [log closeFile];
        return NO;
    }
    [log closeFile];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *timer) {
        [weakSelf openWhenReady:ready];
    }];
    return YES;
}

- (void)openWhenReady:(NSURL *)ready {
    NSData *data = [NSData dataWithContentsOfURL:ready];
    if (data == nil) return;
    NSDictionary *record = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![record isKindOfClass:NSDictionary.class] ||
        ![record[@"pid"] isEqual:@(self.server.processIdentifier)] ||
        ![record[@"api_state"] isEqual:@"ready"] ||
        ![record[@"api_url"] isEqual:@"http://127.0.0.1:8097"]) return;

    [self.timer invalidate];
    self.serviceURL = [NSURL URLWithString:record[@"api_url"]];
    self.webView = [[WKWebView alloc] initWithFrame:NSZeroRect];
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.window.contentView = self.webView;
    NSURLComponents *page = [NSURLComponents componentsWithURL:self.serviceURL resolvingAgainstBaseURL:NO];
    NSString *language = [NSLocale.preferredLanguages.firstObject componentsSeparatedByString:@"-"].firstObject.lowercaseString;
    if (language.length) {
        page.queryItems = @[[NSURLQueryItem queryItemWithName:@"systemLang" value:language]];
    }
    [self.webView loadRequest:[NSURLRequest requestWithURL:page.URL]];
}

- (BOOL)isLocalPage:(NSURL *)url {
    return [url.scheme isEqual:self.serviceURL.scheme] && [url.host isEqual:self.serviceURL.host] &&
           [url.port isEqual:self.serviceURL.port];
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action
                         decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    NSURL *url = action.request.URL;
    if ([self isLocalPage:url]) {
        decide(WKNavigationActionPolicyAllow);
        return;
    }
    if (action.navigationType == WKNavigationTypeLinkActivated &&
        ([url.scheme isEqual:@"https"] || [url.scheme isEqual:@"http"])) {
        [NSWorkspace.sharedWorkspace openURL:url];
    }
    decide(WKNavigationActionPolicyCancel);
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)config
                    forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features {
    if ([self isLocalPage:action.request.URL]) [webView loadRequest:action.request];
    return nil;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)application {
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self.timer invalidate];
    self.server.terminationHandler = nil;
    [self.owner.fileHandleForWriting closeFile];
    if (self.runDirectory) [NSFileManager.defaultManager removeItemAtURL:self.runDirectory error:nil];
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) StrataApp *delegate = [[StrataApp alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
