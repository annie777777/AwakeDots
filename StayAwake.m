#include <sys/socket.h>
#include <sys/un.h>
#include <poll.h>
#include <fcntl.h>
#import <dlfcn.h>
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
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

enum {
    Diameter = 40, Spacing = 8, ShadowInset = 3,
    Width = 3 * Diameter + 2 * Spacing + 2 * ShadowInset,
    Height = Diameter + 2 * ShadowInset, HandleThickness = 20,
    GripWidth = 10, GripLength = 34, GripInset = 2
};
static const CGFloat SnapDistance = 18;
static const NSTimeInterval CollapseDelay = 0.65;
static const NSTimeInterval HintDelay = 0.35;

typedef NS_ENUM(NSInteger, DockEdge) {
    DockEdgeNone, DockEdgeLeft, DockEdgeRight, DockEdgeBottom, DockEdgeTop
};

static CGFloat clampOrigin(CGFloat origin, CGFloat minimum, CGFloat maximum, CGFloat length) {
    return MAX(minimum, MIN(MAX(minimum, maximum - length), origin));
}

static DockEdge nearestEdge(NSRect frame, NSRect screen) {
    CGFloat distances[] = {
        fabs(NSMinX(frame) - NSMinX(screen)), fabs(NSMaxX(frame) - NSMaxX(screen)),
        fabs(NSMinY(frame) - NSMinY(screen)), fabs(NSMaxY(frame) - NSMaxY(screen))
    };
    DockEdge edge = DockEdgeNone;
    CGFloat nearest = SnapDistance + 0.01;
    for (NSInteger i = 0; i < 4; i++) {
        if (distances[i] < nearest) {
            nearest = distances[i];
            edge = DockEdgeLeft + i;
        }
    }
    return edge;
}

static NSRect dockFrame(NSRect expanded, NSRect screen, DockEdge edge, BOOL collapsed) {
    NSRect frame = NSMakeRect(
        clampOrigin(expanded.origin.x, NSMinX(screen), NSMaxX(screen), Width),
        clampOrigin(expanded.origin.y, NSMinY(screen), NSMaxY(screen), Height),
        Width, Height);
    if (collapsed && (edge == DockEdgeLeft || edge == DockEdgeRight)) {
        frame.origin.y += ShadowInset;
        frame.size = NSMakeSize(HandleThickness, Diameter);
    } else if (collapsed && (edge == DockEdgeBottom || edge == DockEdgeTop)) {
        frame.origin.x = NSMidX(frame) - Diameter / 2;
        frame.size = NSMakeSize(Diameter, HandleThickness);
    }
    if (edge == DockEdgeLeft) frame.origin.x = NSMinX(screen);
    if (edge == DockEdgeRight) frame.origin.x = NSMaxX(screen) - frame.size.width;
    if (edge == DockEdgeBottom) frame.origin.y = NSMinY(screen);
    if (edge == DockEdgeTop) frame.origin.y = NSMaxY(screen) - frame.size.height;
    return frame;
}

static NSRect gripFrame(DockEdge edge) {
    CGFloat margin = (Diameter - GripLength) / 2.0;
    CGFloat far = HandleThickness - GripInset - GripWidth;
    if (edge == DockEdgeTop || edge == DockEdgeBottom)
        return NSMakeRect(margin, edge == DockEdgeTop ? far : GripInset, GripLength, GripWidth);
    return NSMakeRect(edge == DockEdgeRight ? far : GripInset, margin, GripWidth, GripLength);
}

static NSPoint stripOffset(DockEdge edge, CGFloat reveal) {
    CGFloat x = (1 - reveal) * (Width - GripWidth);
    CGFloat y = (1 - reveal) * (Height - GripWidth);
    switch (edge) {
        case DockEdgeLeft: return NSMakePoint(-x, 0);
        case DockEdgeRight: return NSMakePoint(x, 0);
        case DockEdgeBottom: return NSMakePoint(0, -y);
        case DockEdgeTop: return NSMakePoint(0, y);
        case DockEdgeNone: return NSZeroPoint;
    }
}

static CGFloat smoothStep(CGFloat fraction) {
    CGFloat t = MAX(0, MIN(1, fraction));
    return t * t * (3 - 2 * t);
}

static NSScreen *screenAtPoint(NSPoint point) {
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(point, screen.frame)) return screen;
    }
    return nil;
}

static NSRect hintFrame(NSRect button, NSSize size, NSRect visible) {
    const CGFloat gap = 7;
    CGFloat x = clampOrigin(NSMidX(button) - size.width / 2, NSMinX(visible) + 4,
                            NSMaxX(visible) - 4, size.width);
    CGFloat below = NSMinY(button) - gap - size.height;
    CGFloat y = below >= NSMinY(visible) + 4 ? below : NSMaxY(button) + gap;
    y = clampOrigin(y, NSMinY(visible) + 4, NSMaxY(visible) - 4, size.height);
    return (NSRect){NSMakePoint(x, y), size};
}

@interface FloatingMaterial : NSView
@property (readonly, strong) NSView *contents;
- (instancetype)initWithFrame:(NSRect)frame radius:(CGFloat)radius glass:(BOOL)glass;
- (void)refreshMaterial;
- (BOOL)hasLiveBlur;
@end

@implementation FloatingMaterial {
    NSVisualEffectView *blur;
    CGFloat radius;
    BOOL isControl;
}
- (instancetype)initWithFrame:(NSRect)frame radius:(CGFloat)corners glass:(BOOL)glass {
    if ((self = [super initWithFrame:frame])) {
        radius = corners;
        isControl = glass;
        self.wantsLayer = YES;
        self.layer.cornerRadius = corners;
        self.layer.masksToBounds = YES;
        // This is a transparent panel over *other windows*. Sample them directly
        // and keep the controls outside the material so their ink stays crisp.
        blur = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        blur.material = glass ? NSVisualEffectMaterialHUDWindow : NSVisualEffectMaterialToolTip;
        blur.state = NSVisualEffectStateActive;
        blur.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:blur];
        _contents = [[NSView alloc] initWithFrame:self.bounds];
        _contents.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_contents];
        [self refreshMaterial];
    }
    return self;
}
- (void)layout {
    [super layout];
    NSSize size = self.bounds.size;
    if (NSIsEmptyRect(self.bounds) || NSEqualSizes(size, blur.maskImage.size)) return;
    CGFloat corner = radius;
    blur.maskImage = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.blackColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:corner yRadius:corner] fill];
        return YES;
    }];
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self refreshMaterial];
}
- (void)refreshMaterial {
    if (!blur) return;
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    BOOL solid = workspace.accessibilityDisplayShouldReduceTransparency ||
                 workspace.accessibilityDisplayShouldIncreaseContrast;
    blur.hidden = solid;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = solid ? NSColor.windowBackgroundColor.CGColor : NULL;
        self.layer.borderWidth = solid ? 1.0 : 0.5;
        self.layer.borderColor = (solid ? NSColor.labelColor :
            isControl ? [NSColor.labelColor colorWithAlphaComponent:0.18] : NSColor.separatorColor).CGColor;
    }];
    self.needsLayout = YES;
}
- (BOOL)hasLiveBlur {
    return !blur.hidden && blur.state == NSVisualEffectStateActive &&
        blur.material == NSVisualEffectMaterialHUDWindow &&
        blur.blendingMode == NSVisualEffectBlendingModeBehindWindow &&
        !self.layer.backgroundColor && !_contents.layer.backgroundColor;
}
@end

// A narrow glass grip sits inside a larger pointer target. No arrow or
// extra badge. Blue indicates an assertion, two segments indicate lid mode.
@interface EdgeHandle : NSButton
@property DockEdge edge;
@property BOOL awake, lid;
@end
@implementation EdgeHandle
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)isFlipped { return NO; }
- (void)drawRect:(NSRect)dirty {
    // Extend the tracking surface to the last pixel at the screen edge.
    [[NSColor.labelColor colorWithAlphaComponent:0.006] setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    NSRect grip = gripFrame(self.edge);
    BOOL vertical = NSHeight(grip) > NSWidth(grip);
    NSBezierPath *rim = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(grip, 0.6, 0.6) xRadius:4.4 yRadius:4.4];
    [[NSColor.whiteColor colorWithAlphaComponent:0.38] setStroke];
    rim.lineWidth = 0.5;
    [rim stroke];
    NSColor *ink = self.awake ? NSColor.systemBlueColor : [NSColor.labelColor colorWithAlphaComponent:0.64];
    [ink setFill];
    NSInteger count = self.lid ? 2 : 1;
    CGFloat length = self.lid ? 8 : 18;
    for (NSInteger i = 0; i < count; i++) {
        CGFloat offset = self.lid ? (i ? 5.5 : -5.5) : 0;
        NSRect bar = vertical ? NSMakeRect(NSMidX(grip)-1.25, NSMidY(grip)+offset-length/2, 2.5, length)
                              : NSMakeRect(NSMidX(grip)+offset-length/2, NSMidY(grip)-1.25, length, 2.5);
        [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:1.25 yRadius:1.25] fill];
    }
}
@end

// Keep a small contact shadow under each disk. The default floating-panel
// shadow casts a large dark cloud over the desktop and across the gaps.
@interface ControlStrip : NSView
@property BOOL moving;
@end
@implementation ControlStrip
- (NSView *)hitTest:(NSPoint)point {
    return self.moving ? nil : [super hitTest:point];
}
- (void)drawRect:(NSRect)dirty {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    if (workspace.accessibilityDisplayShouldIncreaseContrast ||
        workspace.accessibilityDisplayShouldReduceTransparency) return;
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowOffset = NSMakeSize(0.35, -0.9);
    shadow.shadowBlurRadius = 2.5;
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.22];
    [shadow set];
    [NSColor.blackColor setFill];
    for (NSView *control in self.subviews) {
        NSBezierPath *disk = [NSBezierPath bezierPathWithOvalInRect:control.frame];
        NSBezierPath *outside = [NSBezierPath bezierPathWithRect:self.bounds];
        [outside appendBezierPath:disk];
        outside.windingRule = NSWindingRuleEvenOdd;
        [NSGraphicsContext saveGraphicsState];
        [outside addClip];
        [disk fill];
        [NSGraphicsContext restoreGraphicsState];
    }
    [NSGraphicsContext restoreGraphicsState];
}
@end

@interface DockSurface : NSView
@property (copy) void (^pointerChanged)(BOOL inside);
@end

@implementation DockSurface {
    NSTrackingArea *tracking;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (tracking) [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:tracking];
}
- (void)mouseEntered:(NSEvent *)event { if (self.pointerChanged) self.pointerChanged(YES); }
- (void)mouseExited:(NSEvent *)event { if (self.pointerChanged) self.pointerChanged(NO); }
@end

static NSImage *symbolImage(NSString *name, CGFloat size, NSFontWeight weight) {
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:size weight:weight];
    if (@available(macOS 13.0, *)) {
        config = [config configurationByApplyingConfiguration:NSImageSymbolConfiguration.configurationPreferringMonochrome];
    }
    return [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] imageWithSymbolConfiguration:config];
}

static NSImage *awakeImage(BOOL filled, CGFloat size, NSFontWeight weight) {
    return symbolImage(filled ? @"cup.and.heat.waves.fill" : @"cup.and.heat.waves", size, weight)
        ?: symbolImage(filled ? @"cup.and.saucer.fill" : @"cup.and.saucer", size, weight)
        ?: symbolImage(filled ? @"sun.max.fill" : @"sun.max", size, weight);
}

// Draw the strip symbols on the same 20 pt grid. The menu bar and smaller
// edge handle keep their own optically sized system symbols.
typedef NS_ENUM(NSInteger, StripGlyph) { StripCup, StripCupFilled, StripLaptop, StripLock };

static NSImage *stripSymbol(StripGlyph glyph) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(20,20) flipped:NO drawingHandler:^BOOL(NSRect __unused rect) {
        [NSColor.blackColor set];
        NSBezierPath *lines = [NSBezierPath bezierPath];
        lines.lineCapStyle = NSLineCapStyleRound;
        lines.lineJoinStyle = NSLineJoinStyleRound;
        lines.lineWidth = 1.6;
        if (glyph == StripCup || glyph == StripCupFilled) {
            [lines moveToPoint:NSMakePoint(3.1,10.9)];
            [lines lineToPoint:NSMakePoint(14.9,10.9)];
            [lines lineToPoint:NSMakePoint(14.9,9.6)];
            [lines curveToPoint:NSMakePoint(9,4) controlPoint1:NSMakePoint(14.9,6.1) controlPoint2:NSMakePoint(12.6,4)];
            [lines curveToPoint:NSMakePoint(3.1,9.6) controlPoint1:NSMakePoint(5.4,4) controlPoint2:NSMakePoint(3.1,6.1)];
            [lines closePath];
            if (glyph == StripCupFilled) [lines fill];
            [lines moveToPoint:NSMakePoint(14.9,10.4)];
            [lines curveToPoint:NSMakePoint(14,6.3) controlPoint1:NSMakePoint(18.9,10.7) controlPoint2:NSMakePoint(18.7,5.8)];
            [lines stroke];
            [lines removeAllPoints];
            lines.lineWidth = 1.35;
            for (int i = -1; i <= 1; i++) {
                CGFloat x = 9 + i * 3.25;
                CGFloat top = i == 0 ? 16.6 : 16;
                [lines moveToPoint:NSMakePoint(x + 0.25,13.2)];
                [lines curveToPoint:NSMakePoint(x - 0.25,top)
                      controlPoint1:NSMakePoint(x+1.5,14.2) controlPoint2:NSMakePoint(x-1.5,top-1)];
            }
        } else if (glyph == StripLaptop) {
            [lines moveToPoint:NSMakePoint(3.6,5.1)];
            [lines lineToPoint:NSMakePoint(3.6,14)];
            [lines curveToPoint:NSMakePoint(4.8,15.2) controlPoint1:NSMakePoint(3.6,14.8) controlPoint2:NSMakePoint(4,15.2)];
            [lines lineToPoint:NSMakePoint(15.2,15.2)];
            [lines curveToPoint:NSMakePoint(16.4,14) controlPoint1:NSMakePoint(16,15.2) controlPoint2:NSMakePoint(16.4,14.8)];
            [lines lineToPoint:NSMakePoint(16.4,5.1)];
            [lines moveToPoint:NSMakePoint(1.8,5.1)];
            [lines lineToPoint:NSMakePoint(18.2,5.1)];
        } else {
            [lines appendBezierPathWithRoundedRect:NSMakeRect(4.7,3.9,10.6,7.5) xRadius:1.7 yRadius:1.7];
            [lines moveToPoint:NSMakePoint(6.8,11.4)];
            [lines lineToPoint:NSMakePoint(6.8,13.2)];
            [lines appendBezierPathWithArcWithCenter:NSMakePoint(10,13.2) radius:3.2 startAngle:180 endAngle:0 clockwise:YES];
            [lines lineToPoint:NSMakePoint(13.2,11.4)];
        }
        [lines stroke];
        return YES;
    }];
    image.template = YES;
    return image;
}

static NSColor *toggleBlue(void) {
    // Selected controls keep a light, translucent surface in both appearances.
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast
        ? [NSColor colorWithSRGBRed:0 green:0.26 blue:0.64 alpha:1]
        : [NSColor colorWithSRGBRed:0 green:0.44 blue:0.94 alpha:1];
}

@interface Orb : NSButton
@property BOOL active;
@property (copy) NSString *functionName;
@property (copy) void (^hoverChanged)(Orb *orb, BOOL entered);
@property (copy) void (^dragPanel)(NSPoint origin, NSPoint pointer);
@property (copy) void (^finishDrag)(void);
@end
@implementation Orb {
    NSPoint start, origin;
    BOOL moved, hover, pressed;
    NSTrackingArea *area;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)containsControlPoint:(NSPoint)point {
    NSRect bounds = self.bounds;
    return hypot(point.x - NSMidX(bounds), point.y - NSMidY(bounds)) <= NSWidth(bounds) / 2;
}
- (NSView *)hitTest:(NSPoint)point {
    if (![self containsControlPoint:[self convertPoint:point fromView:self.superview]]) return nil;
    return [super hitTest:point];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if(area) [self removeTrackingArea:area];
    area=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingActiveAlways|NSTrackingInVisibleRect|NSTrackingMouseEnteredAndExited owner:self userInfo:nil];
    [self addTrackingArea:area];
}
- (void)mouseEntered:(NSEvent *)event {
    hover = YES;
    self.needsDisplay = YES;
    if (self.hoverChanged) self.hoverChanged(self, YES);
}
- (void)mouseExited:(NSEvent *)event {
    hover = NO;
    self.needsDisplay = YES;
    if (self.hoverChanged) self.hoverChanged(self, NO);
}
- (void)drawRect:(NSRect)dirty {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    BOOL plain = workspace.accessibilityDisplayShouldReduceTransparency ||
                 workspace.accessibilityDisplayShouldIncreaseContrast;
    NSBezierPath *disk = [NSBezierPath bezierPathWithOvalInRect:self.bounds];
    if (self.active || hover || pressed) {
        NSColor *surface = self.active
            ? [NSColor colorWithWhite:pressed ? 0.90 : hover ? 0.97 : 1 alpha:plain ? 1 : 0.78]
            : [NSColor.labelColor colorWithAlphaComponent:pressed ? 0.16 : 0.07];
        [surface setFill];
        [disk fill];
    }
    if (!plain) {
        // The face is almost flat in the middle. Reverse the lighting on
        // mouse-down so a pressed button feels recessed without moving it.
        NSGradient *face = [[NSGradient alloc] initWithColorsAndLocations:
            [NSColor colorWithWhite:1 alpha:0.40], 0.0,
            [NSColor colorWithWhite:1 alpha:0.16], 0.055,
            NSColor.clearColor, 0.17,
            [NSColor colorWithWhite:0 alpha:0.016], 0.79,
            [NSColor colorWithWhite:0 alpha:pressed ? 0.20 : 0.07], 0.96,
            [NSColor colorWithWhite:1 alpha:0.08], 1.0, nil];
        [face drawInBezierPath:disk angle:pressed ? -90 : 90];
        NSBezierPath *rim = [disk copy];
        [rim appendBezierPath:[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(self.bounds, 0.95, 0.95)]];
        rim.windingRule = NSWindingRuleEvenOdd;
        NSGradient *edge = [[NSGradient alloc] initWithColorsAndLocations:
            [NSColor colorWithWhite:1 alpha:0.96], 0.0,
            [NSColor colorWithWhite:1 alpha:0.42], 0.14,
            [NSColor colorWithWhite:0 alpha:0.09], 0.48,
            [NSColor colorWithWhite:1 alpha:0.26], 0.86,
            [NSColor colorWithWhite:1 alpha:0.90], 1.0, nil];
        [edge drawInBezierPath:rim angle:pressed ? -90 : 90];
    }
    [super drawRect:dirty];
}
- (void)mouseDown:(NSEvent *)event {
    if (self.hoverChanged) self.hoverChanged(self, NO);
    start=NSEvent.mouseLocation;
    origin=self.window.frame.origin;
    moved=NO; pressed=YES; self.needsDisplay=YES;
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint p=NSEvent.mouseLocation;
    CGFloat dx=p.x-start.x, dy=p.y-start.y;
    if (!self.dragPanel || (!moved && hypot(dx,dy)<3)) return;
    moved=YES; pressed=NO; self.needsDisplay=YES;
    self.dragPanel(NSMakePoint(origin.x+dx,origin.y+dy), p);
}
- (void)mouseUp:(NSEvent *)event {
    pressed=NO; self.needsDisplay=YES;
    if (!moved) {
        if ([self containsControlPoint:[self convertPoint:event.locationInWindow fromView:nil]])
            [self sendAction:self.action to:self.target];
        return;
    }
    if (self.finishDrag) self.finishDrag();
}
- (void)rightMouseDown:(NSEvent *)event {
    if (self.hoverChanged) self.hoverChanged(self, NO);
    [NSMenu popUpContextMenu:self.menu withEvent:event forView:self];
}
@end

@interface Controller : NSObject <NSApplicationDelegate,NSWindowDelegate>
@end
@implementation Controller {
    NSWindow *window;
    ControlStrip *toolbar;
    NSView *edgeGroup;
    FloatingMaterial *edgeSurface, *hintSurface;
    EdgeHandle *handle;
    NSScreen *dockScreen;
    NSRect expandedFrame;
    DockEdge dockedEdge;
    BOOL retracted, dragging;
    CGFloat reveal, startReveal;
    CFTimeInterval motionStart, motionDuration;
    id motionClock;
    NSTimer *collapseTimer;
    NSTimer *hintTimer;
    __weak Orb *hoveredOrb;
    NSPanel *hintPanel;
    NSTextField *hintLabel;

    Orb *button;
    BOOL wasAwake;
    NSTask *task;
    int connection;
    NSTimer *timer;
    NSMenuItem *awakeItem, *lidItem;
    NSStatusItem *statusItem;
    Orb *lockButton, *lidButton;

}
- (Orb *)item:(NSImage *)image name:(NSString *)name action:(SEL)action menu:(NSMenu *)menu {
    CGFloat x = ShadowInset + toolbar.subviews.count * (Diameter + Spacing);
    FloatingMaterial *surface = [[FloatingMaterial alloc] initWithFrame:NSMakeRect(x, ShadowInset, Diameter, Diameter)
                                                                 radius:Diameter / 2 glass:YES];
    [toolbar addSubview:surface];
    Orb *b = [[Orb alloc] initWithFrame:surface.bounds];
    b.title=@"";
    b.bordered=NO;
    b.imagePosition=NSImageOnly;
    b.image = image;
    b.contentTintColor = NSColor.labelColor;
    b.functionName = name;
    [b setAccessibilityLabel:name];
    b.target=self;
    b.action=action;
    b.menu=menu;
    __weak Controller *owner = self;
    b.hoverChanged = ^(Orb *orb, BOOL inside) { [owner hoverOnOrb:orb inside:inside]; };
    b.dragPanel = ^(NSPoint origin, NSPoint pointer) { [owner dragPanelTo:origin pointer:pointer]; };
    b.finishDrag = ^{ [owner finishPanelDrag]; };
    [surface.contents addSubview:b];
    return b;
}
- (void)hideHint {
    [hintTimer invalidate];
    hintTimer = nil;
    hoveredOrb = nil;
    [hintPanel orderOut:nil];
}
- (void)layoutHintFor:(Orb *)orb {
    if (!hintPanel) {
        hintPanel = [[NSPanel alloc] initWithContentRect:NSZeroRect
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        hintPanel.backgroundColor = NSColor.clearColor;
        hintPanel.opaque = NO;
        hintPanel.hasShadow = YES;
        hintPanel.ignoresMouseEvents = YES;
        hintPanel.hidesOnDeactivate = NO;
        hintPanel.becomesKeyOnlyIfNeeded = YES;
        hintPanel.level = NSFloatingWindowLevel + 1;
        hintPanel.collectionBehavior = window.collectionBehavior;
        hintSurface = [[FloatingMaterial alloc] initWithFrame:NSZeroRect radius:9 glass:NO];
        hintPanel.contentView = hintSurface;
        hintLabel = [NSTextField labelWithString:@""];
        hintLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
        hintLabel.alignment = NSTextAlignmentCenter;
        [hintSurface.contents addSubview:hintLabel];
    }
    hintLabel.stringValue = orb.active ? [orb.functionName stringByAppendingString:@" · 已开启"] : orb.functionName;
    NSSize textSize = hintLabel.intrinsicContentSize;
    NSSize size = NSMakeSize(ceil(textSize.width) + 24, 30);
    NSRect anchor = [window convertRectToScreen:[orb convertRect:orb.bounds toView:nil]];
    NSScreen *screen = window.screen ?: dockScreen;
    [hintPanel setFrame:hintFrame(anchor, size, screen.visibleFrame) display:YES];
    hintLabel.frame = NSMakeRect(0, floor((size.height - textSize.height) / 2), size.width, textSize.height);
}
- (void)showHoverHint:(NSTimer *)timer {
    hintTimer = nil;
    Orb *orb = hoveredOrb;
    if (!orb || dragging || retracted || toolbar.moving || !window.isVisible) return;
    NSRect anchor = [window convertRectToScreen:[orb convertRect:orb.bounds toView:nil]];
    if (!NSPointInRect(NSEvent.mouseLocation, anchor)) return;
    [self layoutHintFor:orb];
    [hintPanel orderFrontRegardless];
}
- (void)hoverOnOrb:(Orb *)orb inside:(BOOL)inside {
    if (!inside) {
        if (hoveredOrb == orb) [self hideHint];
        return;
    }
    [self hideHint];
    if (!retracted && !dragging && !toolbar.moving) {
        hoveredOrb = orb;
        hintTimer = [NSTimer scheduledTimerWithTimeInterval:HintDelay
            target:self selector:@selector(showHoverHint:) userInfo:nil repeats:NO];
    }
}
- (void)updateHandle {
    handle.edge = dockedEdge;
    handle.awake = task.running || connection != 0;
    handle.lid = connection != 0;
    NSString *status = handle.lid ? @"合盖防休眠已开启" : handle.awake ? @"普通防休眠已开启" : @"防休眠已关闭";
    handle.toolTip = [@"展开 AwakeDots · " stringByAppendingString:status];
    [handle setAccessibilityLabel:handle.toolTip];
    handle.needsDisplay = YES;
}
- (void)stopMotion {
    [motionClock invalidate];
    motionClock = nil;
    toolbar.moving = NO;
}
- (void)applyReveal:(CGFloat)value {
    reveal = value;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [toolbar setFrameOrigin:stripOffset(dockedEdge, value)];
    toolbar.alphaValue = smoothStep(value / 0.52);
    edgeGroup.alphaValue = 1 - smoothStep(value / 0.34);
    [CATransaction commit];
}
// Change window bounds only at the endpoints. Keep the grip fixed in screen
// coordinates while the strip slides inside the expanded, transparent panel.
- (void)placePanelCompact:(BOOL)compact {
    NSRect visible = dockScreen.visibleFrame;
    expandedFrame = dockFrame(expandedFrame, visible, dockedEdge, NO);
    NSRect tab = dockFrame(expandedFrame, visible, dockedEdge, YES);
    NSRect panel = compact ? tab : expandedFrame;
    if (!NSEqualRects(window.frame, panel)) [window setFrame:panel display:NO];
    if (dockedEdge != DockEdgeNone) {
        edgeGroup.frame = NSOffsetRect(tab, -NSMinX(panel), -NSMinY(panel));
        edgeSurface.frame = gripFrame(dockedEdge);
        handle.frame = edgeGroup.bounds;
        [self updateHandle];
    }
}
- (void)layoutPanel {
    if (!dockScreen) return;
    [self stopMotion];
    if (dockedEdge == DockEdgeNone) retracted = NO;
    [self placePanelCompact:retracted];
    toolbar.hidden = retracted;
    edgeGroup.hidden = handle.hidden = !retracted;
    [self applyReveal:retracted ? 0 : 1];
}
- (void)advanceMotion:(CFTimeInterval)now {
    CGFloat t = MAX(0, MIN(1, (now - motionStart) / motionDuration));
    if (t >= 1) {
        [self layoutPanel];
        // Moving views can pass under a stationary cursor. Start a tooltip
        // only for the button under the pointer once the motion settles.
        if (!retracted && window.isVisible && !dragging) {
            NSPoint local = [window convertPointFromScreen:NSEvent.mouseLocation];
            NSView *hit = [window.contentView hitTest:local];
            if ([hit isKindOfClass:Orb.class]) [self hoverOnOrb:(Orb *)hit inside:YES];
        }
        return;
    }
    // Quick departure and a long, smooth landing. Both ends have zero
    // velocity, and reversing uses the actual current position.
    CGFloat u = 1 - t;
    CGFloat eased = retracted ? smoothStep(t) : 1 - u*u*u*u * (1 + 4*t);
    [self applyReveal:startReveal + ((retracted ? 0 : 1) - startReveal) * eased];
}
- (void)displayTick:(CADisplayLink *)link API_AVAILABLE(macos(14.0)) {
    if (link == motionClock) [self advanceMotion:link.targetTimestamp];
}
- (void)timerTick:(NSTimer *)tick {
    if (tick == motionClock) [self advanceMotion:CACurrentMediaTime()];
}
- (void)transitionToCompact:(BOOL)compact {
    if (retracted == compact || dockedEdge == DockEdgeNone) return;
    [self hideHint];
    retracted = compact;
    CGFloat distance = compact ? reveal : 1 - reveal;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ||
        !window.isVisible || distance < 0.001) {
        [self layoutPanel];
        return;
    }
    startReveal = reveal;
    motionDuration = (compact ? 0.19 : 0.245) * sqrt(distance);
    toolbar.moving = YES;
    [self placePanelCompact:NO];
    [self applyReveal:reveal];
    toolbar.hidden = edgeGroup.hidden = handle.hidden = NO;
    motionStart = CACurrentMediaTime();
    if (motionClock) return;
    if (@available(macOS 14.0, *)) {
        CADisplayLink *link = [dockScreen displayLinkWithTarget:self selector:@selector(displayTick:)];
        float fps = dockScreen.maximumFramesPerSecond;
        if (fps > 0) link.preferredFrameRateRange = CAFrameRateRangeMake(MIN(60, fps), fps, fps);
        motionClock = link;
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    } else {
        NSTimer *tick = [NSTimer timerWithTimeInterval:1.0/60 target:self
            selector:@selector(timerTick:) userInfo:nil repeats:YES];
        motionClock = tick;
        [NSRunLoop.mainRunLoop addTimer:tick forMode:NSRunLoopCommonModes];
    }
}
- (void)cancelCollapse {
    [collapseTimer invalidate];
    collapseTimer = nil;
}
- (void)collapseIfOutside:(NSTimer *)timer {
    collapseTimer = nil;
    if (dragging || dockedEdge == DockEdgeNone || NSPointInRect(NSEvent.mouseLocation, window.frame)) return;
    [self transitionToCompact:YES];
}
- (void)scheduleCollapse {
    [self cancelCollapse];
    if (!dragging && dockedEdge != DockEdgeNone && !retracted) {
        collapseTimer = [NSTimer scheduledTimerWithTimeInterval:CollapseDelay
            target:self selector:@selector(collapseIfOutside:) userInfo:nil repeats:NO];
    }
}
- (void)expandPanel:(id)sender {
    [self cancelCollapse];
    [self transitionToCompact:NO];
}
- (void)showControls:(id)sender {
    [self expandPanel:nil];
    [window orderFrontRegardless];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)application hasVisibleWindows:(BOOL)visible {
    [self showControls:nil];
    return NO;
}
- (void)accessibilityAppearanceChanged:(NSNotification *)notification {
    if (motionClock && NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) [self layoutPanel];
    for (FloatingMaterial *surface in toolbar.subviews) [surface refreshMaterial];
    toolbar.needsDisplay = YES;
    [edgeSurface refreshMaterial];
    [hintSurface refreshMaterial];
    [self refresh];
}
- (void)pointerChanged:(BOOL)inside {
    if (inside) [self expandPanel:nil];
    else {
        [self hideHint];
        [self scheduleCollapse];
    }
}
- (void)dragPanelTo:(NSPoint)origin pointer:(NSPoint)pointer {
    NSScreen *screen = screenAtPoint(pointer);
    if (!screen) return;
    dragging = YES;
    [self hideHint];
    [self cancelCollapse];
    dockScreen = screen;
    dockedEdge = DockEdgeNone;
    expandedFrame.origin = origin;
    [self layoutPanel];
}
- (void)finishPanelDrag {
    dragging = NO;
    dockedEdge = nearestEdge(expandedFrame, dockScreen.visibleFrame);
    [self layoutPanel];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:NSStringFromPoint(expandedFrame.origin) forKey:@"position"];
    [defaults setInteger:dockedEdge forKey:@"dockedEdge"];
    [self scheduleCollapse];
}
- (void)applicationDidChangeScreenParameters:(NSNotification *)notification {
    [self hideHint];
    dockScreen = screenAtPoint(NSMakePoint(NSMidX(expandedFrame), NSMidY(expandedFrame))) ?: NSScreen.mainScreen;
    [self layoutPanel];
}
- (void)refresh {
    BOOL on=task.running, lid=connection!=0;
    if (button.active != on) button.image = stripSymbol(on ? StripCupFilled : StripCup);
    button.active=on;
    button.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    button.contentTintColor = on ? toggleBlue() : NSColor.labelColor;
    [button setAccessibilityHelp:lid ? @"关闭普通和合盖防休眠" : on ? @"关闭普通防休眠" : @"开启普通防休眠"];
    lidButton.active=lid;
    lidButton.state = lid ? NSControlStateValueOn : NSControlStateValueOff;
    lidButton.contentTintColor = lid ? toggleBlue() : NSColor.labelColor;
    [lidButton setAccessibilityHelp:lid ? @"关闭合盖防休眠" : @"开启合盖防休眠"];
    lockButton.contentTintColor = NSColor.labelColor;
    [lockButton setAccessibilityHelp:on ? @"锁屏并保持当前模式" : @"开启普通防休眠并锁屏"];
    awakeItem.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    lidItem.state=lid ? NSControlStateValueOn : NSControlStateValueOff;
    NSString *statusLabel = lid ? @"AwakeDots，合盖防休眠已开启" :
        on ? @"AwakeDots，普通防休眠已开启" : @"AwakeDots，防休眠已关闭";
    NSImage *statusIcon = lid ? symbolImage(@"laptopcomputer", 14, NSFontWeightMedium)
                             : awakeImage(on, 15, NSFontWeightMedium);
    statusIcon.template = YES;
    statusItem.button.image = statusIcon;
    statusItem.button.toolTip = statusLabel;
    [statusItem.button setAccessibilityLabel:statusLabel];
    [self updateHandle];
    for(Orb *b in @[button,lidButton,lockButton]) {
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
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    BOOL testing = [arguments containsObject:@"--ui-test"];
    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    awakeItem = [menu addItemWithTitle:@"普通防休眠" action:@selector(toggle:) keyEquivalent:@""];
    awakeItem.target = self;
    lidItem = [menu addItemWithTitle:@"合盖防休眠" action:@selector(lid:) keyEquivalent:@""];
    lidItem.target = self;
    [menu addItemWithTitle:@"锁屏" action:@selector(lockScreen:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"显示悬浮栏" action:@selector(showControls:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"退出 AwakeDots" action:@selector(terminate:) keyEquivalent:@"q"].target = NSApp;
    if (!testing) {
        statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
        statusItem.menu = menu;
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    dockScreen = NSScreen.mainScreen;
    NSRect visible = dockScreen.visibleFrame;
    expandedFrame = NSMakeRect(NSMaxX(visible) - Width - 23, NSMaxY(visible) - 78, Width, Height);
    NSString *saved = [defaults stringForKey:@"position"];
    if (saved) {
        NSPoint origin = NSPointFromString(saved);
        NSScreen *display = screenAtPoint(origin);
        if (display) {
            dockScreen = display;
            expandedFrame.origin = origin;
            NSInteger storedEdge = [defaults integerForKey:@"dockedEdge"];
            if ([defaults objectForKey:@"dockedEdge"]) {
                if (storedEdge >= DockEdgeNone && storedEdge <= DockEdgeTop) dockedEdge = storedEdge;
            } else {
                NSRect fitted = dockFrame(expandedFrame, dockScreen.visibleFrame, DockEdgeNone, NO);
                dockedEdge = nearestEdge(fitted, dockScreen.visibleFrame);
            }
        }
    }
    window = [[NSPanel alloc] initWithContentRect:expandedFrame styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    window.opaque = NO;
    window.backgroundColor = NSColor.clearColor;
    window.hasShadow = NO;
    window.animationBehavior = NSWindowAnimationBehaviorNone;
    window.hidesOnDeactivate = NO;
    window.level = NSFloatingWindowLevel;
    window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary;
    window.delegate = self;
    window.releasedWhenClosed = NO;
    DockSurface *surface = [[DockSurface alloc] initWithFrame:NSMakeRect(0, 0, Width, Height)];
    __weak Controller *owner = self;
    surface.pointerChanged = ^(BOOL inside) { [owner pointerChanged:inside]; };
    surface.wantsLayer = YES;
    window.contentView = surface;
    toolbar = [[ControlStrip alloc] initWithFrame:surface.bounds];
    [surface addSubview:toolbar];
    button = [self item:stripSymbol(StripCup) name:@"普通防休眠" action:@selector(toggle:) menu:menu];
    lidButton = [self item:stripSymbol(StripLaptop) name:@"合盖防休眠" action:@selector(lid:) menu:menu];
    lockButton = [self item:stripSymbol(StripLock) name:@"锁屏" action:@selector(lockScreen:) menu:menu];
    for (Orb *toggle in @[button, lidButton]) {
        [toggle setButtonType:NSButtonTypeToggle];
        // The disk and symbol indicate state. Don't also dim off-state glyphs.
        [(NSButtonCell *)toggle.cell setShowsStateBy:NSNoCellMask];
    }
    edgeGroup = [[NSView alloc] initWithFrame:NSZeroRect];
    [surface addSubview:edgeGroup];
    edgeSurface = [[FloatingMaterial alloc] initWithFrame:NSZeroRect radius:GripWidth / 2 glass:YES];
    [edgeGroup addSubview:edgeSurface];
    handle = [[EdgeHandle alloc] initWithFrame:NSZeroRect];
    handle.bordered = NO;
    handle.title = @"";
    handle.target = self;
    handle.action = @selector(expandPanel:);
    [edgeGroup addSubview:handle];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
        selector:@selector(accessibilityAppearanceChanged:)
        name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    [self layoutPanel];
    [self refresh];
    if ([arguments containsObject:@"--awake"]) [self toggle:nil];
    if (!testing) {
        [window orderFrontRegardless];
        [self scheduleCollapse];
    }
    if (testing) {
        NSRect normalFrame = [button convertRect:button.bounds toView:toolbar];
        NSRect lidFrame = [lidButton convertRect:lidButton.bounds toView:toolbar];
        NSRect lockFrame = [lockButton convertRect:lockButton.bounds toView:toolbar];
        NSCAssert(NSEqualSizes(normalFrame.size, lidFrame.size) && NSEqualSizes(normalFrame.size, lockFrame.size) &&
                  NSWidth(normalFrame) == NSHeight(normalFrame) && NSMaxX(normalFrame) + Spacing == NSMinX(lidFrame) &&
                  NSMaxX(lidFrame) + Spacing == NSMinX(lockFrame) && NSMaxX(lockFrame) == Width - ShadowInset,
                  @"even circular controls");
        NSCAssert(NSWidth(normalFrame) >= 28 && NSHeight(normalFrame) >= 28 &&
                  NSWidth(lockFrame) >= 28 && HandleThickness >= 20, @"pointer targets");
        NSCAssert(awakeItem.target == self && lidItem.target == self && [menu itemWithTitle:@"锁屏"].target == self,
                  @"commands accessible through the status menu");
        NSCAssert(button.image && lidButton.image && lockButton.image && lidButton.action==@selector(lid:), @"symbols");
        NSCAssert(!window.hasShadow && NSMinX(normalFrame) == ShadowInset &&
                  NSMidY(normalFrame) == Height/2 && NSMidX(lidFrame) == Width/2, @"centered controls with light shadows");
        for (Orb *control in @[button, lidButton, lockButton]) {
            NSCAssert(control.image.template && NSEqualSizes(control.image.size, NSMakeSize(20,20)),
                      @"consistent vector grid and tinting");
        }
        NSCAssert(awakeImage(YES, 15, NSFontWeightMedium) && awakeImage(NO, 15, NSFontWeightMedium),
                  @"menu bar has both cup symbols");
        NSCAssert([lockButton hitTest:NSMakePoint(Diameter/2,Diameter/2)] == lockButton &&
                  ![lockButton hitTest:NSMakePoint(1,1)], @"transparent corners must not lock the screen");
        NSCAssert([button.contentTintColor isEqual:NSColor.labelColor] &&
                  [lidButton.contentTintColor isEqual:NSColor.labelColor], @"idle glyphs follow the system appearance");
        NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
        BOOL expectsBlur = !workspace.accessibilityDisplayShouldIncreaseContrast &&
                           !workspace.accessibilityDisplayShouldReduceTransparency;
        for (FloatingMaterial *material in toolbar.subviews) {
            NSCAssert(material.hasLiveBlur == expectsBlur, @"frosted material follows accessibility settings");
        }
        NSCAssert(edgeSurface.hasLiveBlur == expectsBlur, @"grip uses the same material as the strip");
        NSRect secondary = NSMakeRect(-1440, 30, 1440, 860);
        NSRect middle = NSMakeRect(-850, 400, Width, Height);
        NSCAssert(nearestEdge(middle, secondary) == DockEdgeNone, @"floating stays open");
        for (DockEdge edge = DockEdgeLeft; edge <= DockEdgeTop; edge++) {
            NSRect full = dockFrame(middle, secondary, edge, NO);
            NSRect tab = dockFrame(full, secondary, edge, YES);
            NSCAssert(NSContainsRect(secondary, full) && NSContainsRect(full, tab), @"visible edge handle");
            NSCAssert(nearestEdge(full, secondary) == edge, @"edge selection");
            NSCAssert(MIN(NSWidth(tab), NSHeight(tab)) == HandleThickness, @"compact handle");
            NSCAssert(MAX(NSWidth(tab), NSHeight(tab)) == Diameter &&
                      (NSMidY(full) == NSMidY(tab) || NSMidX(full) == NSMidX(tab)), @"centered tab without shadow inset");
            expandedFrame = middle;
            dockedEdge = edge;
            retracted = YES;
            [self layoutPanel];
            NSCAssert(toolbar.hidden && !handle.hidden && handle.edge == edge, @"handle presentation");
            NSCAssert(NSContainsRect(handle.bounds, edgeSurface.frame) &&
                      MIN(NSWidth(edgeSurface.frame), NSHeight(edgeSurface.frame)) == GripWidth,
                      @"narrow visible grip inside a larger pointer target");
            NSPoint start = stripOffset(edge, 0), end = stripOffset(edge, 1);
            NSCAssert(NSEqualPoints(end, NSZeroPoint) &&
                      ((edge == DockEdgeLeft && start.x < 0) || (edge == DockEdgeRight && start.x > 0) ||
                       (edge == DockEdgeBottom && start.y < 0) || (edge == DockEdgeTop && start.y > 0)),
                      @"each strip slides from its docked edge");
            [self pointerChanged:YES];
            NSCAssert(!retracted && !toolbar.hidden && handle.hidden, @"hover expands");
            [self pointerChanged:NO];
            NSCAssert(collapseTimer.valid, @"leaving schedules collapse");
            [self pointerChanged:YES];
            NSCAssert(!collapseTimer, @"returning cancels collapse");
        }
        expandedFrame.origin.y = NSMidY(dockScreen.visibleFrame) - Height / 2;
        dockedEdge = NSEvent.mouseLocation.x < NSMidX(dockScreen.visibleFrame) ? DockEdgeRight : DockEdgeLeft;
        [self layoutPanel];
        [self pointerChanged:NO];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:CollapseDelay + 0.5];
        while (!retracted && deadline.timeIntervalSinceNow > 0) {
            if (![[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:deadline]) break;
        }
        NSCAssert(retracted && !handle.hidden, @"the idle timer retracts the visible controls");
        [self pointerChanged:YES];
        NSLog(@"Docking: all four edges, delayed collapse and hover expansion verified");
        NSRect lowerLeft = NSMakeRect(NSMinX(secondary), NSMinY(secondary), 34, Height);
        NSRect upperRight = NSMakeRect(NSMaxX(secondary) - 34, NSMaxY(secondary) - Height, 34, Height);
        NSRect lowerHint = hintFrame(lowerLeft, NSMakeSize(90, 26), secondary);
        NSRect upperHint = hintFrame(upperRight, NSMakeSize(90, 26), secondary);
        NSCAssert(NSContainsRect(secondary, lowerHint) && NSMinY(lowerHint) > NSMaxY(lowerLeft), @"bottom edge hint opens above");
        NSCAssert(NSContainsRect(secondary, upperHint) && NSMaxY(upperHint) < NSMinY(upperRight), @"top edge hint opens below");
        NSArray<Orb *> *controls = @[button, lidButton, lockButton];
        NSArray<NSString *> *names = @[@"普通防休眠", @"合盖防休眠", @"锁屏"];
        for (NSUInteger i = 0; i < controls.count; i++) {
            Orb *orb = controls[i];
            orb.hoverChanged(orb, YES);
            NSCAssert(hintTimer.valid && hoveredOrb == orb, @"hover delays the hint");
            [self layoutHintFor:orb];
            NSCAssert([hintLabel.stringValue isEqualToString:names[i]] && hintPanel.ignoresMouseEvents,
                      @"hint names match and never intercept clicks");
            orb.hoverChanged(orb, NO);
            NSCAssert(!hintTimer && !hoveredOrb && !hintPanel.isVisible, @"leave dismisses the hint");
        }
        NSLog(@"Hover labels: three function names, pointer handling and screen-edge placement verified");
        NSImage *laptop=lidButton.image;
        int pair[2];
        NSCAssert(socketpair(AF_UNIX,SOCK_STREAM,0,pair)==0,@"pair");
        [self beginLid:pair[0]];
        NSCAssert(!wasAwake && task.running && lidButton.active && button.active, @"auto on");
        NSCAssert(button.image && [button.contentTintColor isEqual:toggleBlue()] &&
                  [lidButton.contentTintColor isEqual:toggleBlue()] &&
                  [lockButton.contentTintColor isEqual:NSColor.labelColor], @"active tint is limited to toggles");
        [self layoutHintFor:button];
        NSCAssert([hintLabel.stringValue isEqualToString:@"普通防休眠 · 已开启"], @"active state in tooltip");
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
        NSCAssert(button.image && laptop==lidButton.image && [button.contentTintColor isEqual:NSColor.labelColor],
                  @"idle symbols restored");
        NSLog(@"Controls: three circles, corner hit testing, active tints and labels verified");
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
- (void)applicationWillTerminate:(NSNotification *)note {
    [self stopMotion];
    [self cancelCollapse];
    [self hideHint];
    [self endLid];
    stopTask(task);
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    NSLog(@"Exit: running=%d", task.running);
}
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
