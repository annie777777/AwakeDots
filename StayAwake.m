#include <sys/socket.h>
#include <sys/un.h>
#include <poll.h>
#include <fcntl.h>
#import <dlfcn.h>
#import <Cocoa/Cocoa.h>
#import <unistd.h>

NSTask *startTask(NSError **error) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/caffeinate"];
    t.arguments = @[@"-i"];
    return [t launchAndReturnError:error] ? t : nil;
}
void stopTask(NSTask *t) {
    if (t.running) { [t interrupt]; [t waitUntilExit]; }
}

static const CGFloat Width=116, Height=32;

static NSPoint fit(NSPoint p, NSRect r) {
    p.x=MAX(NSMinX(r),MIN(NSMaxX(r)-Width,p.x));
    p.y=MAX(NSMinY(r),MIN(NSMaxY(r)-Height,p.y));
    return p;
}

@interface Orb : NSButton
@property BOOL active;
@end
@implementation Orb {
    NSPoint start, origin;
    BOOL moved, hover, pressed;
    NSTrackingArea *area;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if(area) [self removeTrackingArea:area];
    area=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingActiveAlways|NSTrackingInVisibleRect|NSTrackingMouseEnteredAndExited owner:self userInfo:nil];
    [self addTrackingArea:area];
}
- (void)mouseEntered:(NSEvent *)e { hover=YES; self.needsDisplay=YES; }
- (void)mouseExited:(NSEvent *)e { hover=NO; self.needsDisplay=YES; }
- (void)drawRect:(NSRect)dirty {
    CGFloat alpha = pressed ? 0.28 : hover ? 0.19 : 0.11;
    if (self.active || hover || pressed) {
        NSRect f=NSMakeRect(NSMidX(self.bounds)-15,3,30,26);
        [[self.contentTintColor colorWithAlphaComponent:alpha] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:f xRadius:13 yRadius:13] fill];
    }
    [super drawRect:dirty];
}
- (void)mouseDown:(NSEvent *)event {
    start=NSEvent.mouseLocation;
    origin=self.window.frame.origin;
    moved=NO; pressed=YES; self.needsDisplay=YES;
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint p=NSEvent.mouseLocation;
    CGFloat dx=p.x-start.x, dy=p.y-start.y;
    if (!moved && hypot(dx,dy)<3) return;
    moved=YES; pressed=NO; self.needsDisplay=YES;
    for (NSScreen *screen in NSScreen.screens) {
        if (!NSPointInRect(p,screen.frame)) continue;
        [self.window setFrameOrigin:fit(NSMakePoint(origin.x+dx,origin.y+dy),screen.visibleFrame)];
        break;
    }
}
- (void)mouseUp:(NSEvent *)event {
    pressed=NO; self.needsDisplay=YES;
    if (!moved) {
        if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],self.bounds))
            [self sendAction:self.action to:self.target];
        return;
    }
    NSPoint p=self.window.frame.origin;
    NSRect r=self.window.screen.visibleFrame;
    if (p.x<NSMinX(r)+10) p.x=NSMinX(r)+4;
    if (p.x>NSMaxX(r)-Width-10) p.x=NSMaxX(r)-Width-4;
    if (p.y<NSMinY(r)+10) p.y=NSMinY(r)+4;
    if (p.y>NSMaxY(r)-Height-10) p.y=NSMaxY(r)-Height-4;
    [self.window setFrameOrigin:p];
    [NSUserDefaults.standardUserDefaults setObject:NSStringFromPoint(p) forKey:@"position"];
}
- (void)rightMouseDown:(NSEvent *)event {
    [NSMenu popUpContextMenu:self.menu withEvent:event forView:self];
}
@end

static NSColor *accent(BOOL lid) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        BOOL dark=[[a bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
        if(lid) return dark ? [NSColor colorWithSRGBRed:.34 green:.94 blue:.65 alpha:1] :
                               [NSColor colorWithSRGBRed:.0 green:.45 blue:.24 alpha:1];
        return dark ? [NSColor colorWithSRGBRed:1 green:.81 blue:.29 alpha:1] :
                      [NSColor colorWithSRGBRed:.72 green:.40 blue:.0 alpha:1];
    }];
}

@interface Controller : NSObject <NSApplicationDelegate,NSWindowDelegate>
@end
@implementation Controller {
    NSWindow *window;

    Orb *button;
    BOOL wasAwake;
    NSTask *task;
    int connection;
    NSTimer *timer;
    NSMenuItem *lidItem;
    Orb *lockButton, *lidButton;

}
- (Orb *)item:(NSString *)symbol x:(CGFloat)x width:(CGFloat)width size:(CGFloat)size action:(SEL)action menu:(NSMenu *)menu {
    Orb *b=[[Orb alloc] initWithFrame:NSMakeRect(x,0,width,Height)];
    b.title=@"";
    b.bordered=NO;
    b.focusRingType=NSFocusRingTypeNone;
    b.imagePosition=NSImageOnly;
    b.image=[[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightSemibold]];
    b.target=self;
    b.action=action;
    b.menu=menu;
    [window.contentView addSubview:b];
    return b;
}
- (void)refresh {
    BOOL on=task.running, lid=connection!=0;
    button.active=on;
    button.contentTintColor=on ? accent(NO) : NSColor.secondaryLabelColor;
    button.toolTip=lid ? @"关闭普通和合盖防休眠" : on ? @"关闭普通防休眠" : @"开启普通防休眠";
    lidButton.active=lid;
    lidButton.contentTintColor=lid ? accent(YES) : NSColor.secondaryLabelColor;
    lidButton.toolTip=lid ? (wasAwake ? @"关闭合盖模式，保留普通防休眠" : @"关闭合盖模式，恢复默认休眠") : @"开启合盖防休眠 · 不限时 · 低电量时仍会运行";
    lockButton.contentTintColor=NSColor.labelColor;
    lockButton.toolTip=on ? @"锁屏并保持当前模式" : @"开启普通防休眠并锁屏";
    lidItem.title=lid ? @"关闭合盖防休眠" : @"开启合盖防休眠（不限时）";
    lidItem.state=lid ? NSControlStateValueOn : NSControlStateValueOff;
    for(Orb *b in @[button,lidButton,lockButton]) {
        [b setAccessibilityLabel:b.toolTip];
        b.needsDisplay=YES;
    }
}
- (void)message:(NSString *)text {
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *a = [NSAlert new];
    a.messageText = text;
    [a runModal];
}
- (void)endLid {
    if(!connection) return;
    close(connection);
    connection=0;
    [timer invalidate]; timer=nil;
    if(!wasAwake) { stopTask(task); task=nil; }
    wasAwake=NO;
    [self refresh];
}
- (void)beginLid:(int)fd {
    wasAwake=task.running;
    connection=fd;
    if(!wasAwake) [self toggle:nil];
    if(!task.running) { [self endLid]; return; }
    [self refresh];
    timer=[NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(checkLid:) userInfo:nil repeats:YES];
}
- (void)checkLid:(NSTimer *)sender {
    struct pollfd p={connection,POLLIN,0};
    if (poll(&p,1,0)>0) {
        [self endLid];
        if (system("/usr/sbin/ioreg -r -c IOPMrootDomain -d 1 | /usr/bin/grep -q '\"SleepDisabled\" = No'")!=0)
            [self message:@"请检查系统休眠是否已恢复。"];
    }
}
- (void)lid:(id)sender {
    if (connection) { [self endLid]; return; }
    int fd=socket(AF_UNIX,SOCK_STREAM,0);
    struct sockaddr_un a={.sun_family=AF_UNIX,.sun_path="/var/run/local.awakedots.StayAwake.sock"};
    uid_t uid; gid_t gid;
    int yes=1;
    setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof yes);
    struct pollfd p={fd,POLLIN,0};
    char response=0;
    if (fd<0 || connect(fd,(void*)&a,sizeof a) || getpeereid(fd,&uid,&gid) || uid!=0) {
        if(fd>=0)close(fd);
        [self message:@"后台服务未启动，请先运行「install.command」。"]; return;
    }
    fcntl(fd,F_SETFD,FD_CLOEXEC);
    if(write(fd,"1",1)!=1 || poll(&p,1,4000)<=0 || read(fd,&response,1)!=1 || response!='Y'){
        close(fd); [self message:@"未开启。请检查旧版合盖模式是否仍在运行，以及助手版本是否匹配。"]; return;
    }
    [self beginLid:fd];
}
- (void)toggle:(id)sender {
    if (task.running) {
        [self endLid];
        stopTask(task);
        task = nil;
    } else {
        NSError *err = nil;
        task = startTask(&err);
        if (!task) { [[NSAlert alertWithError:err] runModal]; return; }
        __weak Controller *owner = self;
        task.terminationHandler = ^(NSTask *finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                Controller *controller = owner;
                if (controller && controller->task == finished) { controller->task = nil; [controller endLid]; [controller refresh]; }
            });
        };
    }
    [self refresh];
}
- (void)lockScreen:(id)sender {
    static void *library;
    if (!library) library = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY);
    int (*lockNow)(void) = library ? dlsym(library, "SACLockScreenImmediate") : NULL;
    BOOL testing = [NSProcessInfo.processInfo.arguments containsObject:@"--ui-test"];
    if (lockNow) {
        if (!task.running) [self toggle:nil];
        if (!task.running) return;
        if (testing) { NSLog(@"Lock function available, skipping system lock"); return; }
        if (lockNow() == 0) return;
    }
    if (testing) exit(2);
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"无法确认锁屏成功";
    alert.informativeText = @"请按 ⌃⌘Q 锁定屏幕。";
    [alert runModal];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    lidItem = [menu addItemWithTitle:@"开启合盖防休眠（不限时）" action:@selector(lid:) keyEquivalent:@""];
    lidItem.target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"退出防休眠" action:@selector(terminate:) keyEquivalent:@""].target = NSApp;
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    NSRect frame = NSMakeRect(NSMaxX(screen)-Width-18,NSMaxY(screen)-90,Width,Height);
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"position"];
    if (saved) {
        NSRect candidate = frame;
        candidate.origin = NSPointFromString(saved);
        for (NSScreen *display in NSScreen.screens)
            if (NSPointInRect(candidate.origin,display.visibleFrame)) {
                candidate.origin.x = MIN(candidate.origin.x,NSMaxX(display.visibleFrame)-Width);
                candidate.origin.y = MIN(candidate.origin.y,NSMaxY(display.visibleFrame)-Height);
                frame = candidate;
            }
    }
    window = [[NSPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    window.opaque = NO;
    window.backgroundColor = NSColor.clearColor;
    window.hasShadow = YES;
    window.hidesOnDeactivate = NO;
    window.level = NSFloatingWindowLevel;
    window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary;
    window.delegate = self;
    window.releasedWhenClosed = NO;
    NSVisualEffectView *glass=[[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,0,Width,Height)];
    glass.material=NSVisualEffectMaterialPopover;
    glass.blendingMode=NSVisualEffectBlendingModeBehindWindow;
    glass.state=NSVisualEffectStateActive;
    glass.wantsLayer=YES;
    glass.layer.cornerRadius=Height/2;
    glass.layer.masksToBounds=YES;
    glass.layer.borderWidth=0.5;
    glass.layer.borderColor=[NSColor colorWithWhite:0.56 alpha:0.34].CGColor;
    window.contentView=glass;
    button=[self item:@"sun.max.fill" x:2 width:36 size:16 action:@selector(toggle:) menu:menu];
    lidButton=[self item:@"laptopcomputer" x:38 width:36 size:16 action:@selector(lid:) menu:menu];
    NSBox *line=[[NSBox alloc] initWithFrame:NSMakeRect(76,8,1,16)];
    line.boxType=NSBoxSeparator;
    [glass addSubview:line];
    lockButton=[self item:@"lock.fill" x:79 width:34 size:15 action:@selector(lockScreen:) menu:menu];
    [self refresh];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--awake"]) [self toggle:nil];
    if (![NSProcessInfo.processInfo.arguments containsObject:@"--ui-test"]) [window orderFrontRegardless];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--ui-test"]) {
        NSCAssert(NSMaxX(button.frame)<=NSMinX(lidButton.frame) && NSMaxX(lidButton.frame)<NSMinX(lockButton.frame) && NSMaxX(lockButton.frame)<=Width, @"layout");
        NSCAssert(button.image && lidButton.image && lockButton.image && lidButton.action==@selector(lid:), @"symbols");
        NSImage *sun=button.image, *laptop=lidButton.image;
        int pair[2];
        NSCAssert(socketpair(AF_UNIX,SOCK_STREAM,0,pair)==0,@"pair");
        [self beginLid:pair[0]];
        NSCAssert(!wasAwake && task.running && lidButton.active && button.active, @"auto on");
        [lockButton performClick:nil];
        NSCAssert(!wasAwake && connection && task.running, @"keep lid");
        [lidButton performClick:nil];
        NSCAssert(!task && !connection && !timer && !button.active, @"restore off");
        close(pair[1]);
        [button performClick:nil];
        NSTask *previous=task;
        NSCAssert(socketpair(AF_UNIX,SOCK_STREAM,0,pair)==0,@"pair");
        [self beginLid:pair[0]];
        [lidButton performClick:nil];
        NSCAssert(!connection && task==previous && task.running, @"restore on");
        close(pair[1]);
        NSCAssert(socketpair(AF_UNIX,SOCK_STREAM,0,pair)==0,@"pair");
        [self beginLid:pair[0]];
        [button performClick:nil];
        NSCAssert(!connection && !task && !previous.running && !lidButton.active, @"all off");
        NSCAssert(sun==button.image && laptop==lidButton.image,@"fixed symbols");
        close(pair[1]);
        [lockButton performClick:nil];
        usleep(200000);
        NSCAssert(task.running, @"start");
        NSTask *first = task;
        [lockButton performClick:nil];
        NSCAssert(first == task && task.running, @"keep active");
        [button performClick:nil];
        NSCAssert(!first.running && !task, @"stop");
        [lockButton performClick:nil];
        usleep(200000);
        NSCAssert(task.running, @"restart");
        [window close];
    }
}
- (void)windowWillClose:(NSNotification *)note { [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)note { [self endLid]; stopTask(task); NSLog(@"Exit: running=%d", task.running); }
@end
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1],"--test")) {
            NSError *error = nil;
            NSTask *t = startTask(&error);
            usleep(300000);
            if (!t.running) { NSLog(@"Failed %@",error); return 1; }
            stopTask(t);
            NSLog(@"Stopped: %d, status: %d", !t.running, t.terminationStatus);
            return t.running;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        Controller *delegate = [Controller new];
        NSApp.delegate = delegate;
        [NSApp run];
    }
    return 0;
}
