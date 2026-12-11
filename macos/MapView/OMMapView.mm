#import "OMMapView.h"
#import "OMBookmarksHelper.h"
#import "OMRoutingHelper.h"

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

#include <CoreApi/Framework.h>

#include "iphone/Maps/Core/MapRendering/MetalContextFactory.h"

#include "map/framework.hpp"
#include "map/place_page_info.hpp"

#include "drape_frontend/user_event_stream.hpp"
#include "drape_frontend/gui/skin.hpp"
#include "drape/graphics_context_factory.hpp"
#include "drape/pointers.hpp"

#include "geometry/point2d.hpp"
#include "geometry/screenbase.hpp"

#include <atomic>
#include <cmath>
#include <memory>

@implementation OMMapView
{
  drape_ptr<dp::GraphicsContextFactory> m_contextFactory;
  BOOL m_engineCreated;
  BOOL m_renderingPaused;
  BOOL m_mouseRotating;
  CGFloat m_rotateStartX;
  double m_rotateStartAngle;
  std::atomic<double> m_mapAngle;
  std::unique_ptr<gui::Skin> m_guiSkin;
}

- (instancetype)initWithFrame:(NSRect)frameRect
{
  self = [super initWithFrame:frameRect];
  if (self)
    [self commonInit];
  return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super initWithCoder:coder];
  if (self)
    [self commonInit];
  return self;
}

- (void)commonInit
{
  m_engineCreated = NO;
  self.wantsLayer = YES;
  self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
}

// Top-left origin, matching the engine's pixel coordinate space.
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }

- (CALayer *)makeBackingLayer
{
  CAMetalLayer * layer = [CAMetalLayer layer];
  layer.opaque = YES;
  return layer;
}

#pragma mark - Engine lifecycle

- (CGFloat)backingScale
{
  return self.window != nil ? self.window.backingScaleFactor : 1.0;
}

- (m2::PointU)surfaceSizePx
{
  CGFloat const scale = [self backingScale];
  CGFloat const w = self.bounds.size.width * scale;
  CGFloat const h = self.bounds.size.height * scale;
  return m2::PointU(static_cast<uint32_t>(std::max<CGFloat>(w, 1)), static_cast<uint32_t>(std::max<CGFloat>(h, 1)));
}

- (void)viewDidMoveToWindow
{
  [super viewDidMoveToWindow];
  [self createEngineIfNeeded];

  // The drape engine lives for the whole process and renders through m_contextFactory,
  // which this view owns. Closing the map window would free the factory while render
  // threads still use it, so the app quits with its map window instead (D-08).
  if (self.window != nil)
  {
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(windowWillClose:)
                                               name:NSWindowWillCloseNotification
                                             object:self.window];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(windowOcclusionChanged:)
                                               name:NSWindowDidChangeOcclusionStateNotification
                                             object:self.window];
  }
}

// Like iOS in the background: stop drawing while the window is minimized or fully covered.
- (void)windowOcclusionChanged:(NSNotification *)notification
{
  if (!m_engineCreated)
    return;
  BOOL const visible = (self.window.occlusionState & NSWindowOcclusionStateVisible) != 0;
  if (visible == !m_renderingPaused)
    return;
  m_renderingPaused = !visible;
  if (visible)
    GetFramework().SetRenderingEnabled(nullptr);
  else
    GetFramework().SetRenderingDisabled(false /* destroySurface */);
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow
{
  if (self.window != nil)
  {
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowWillCloseNotification object:self.window];
    [NSNotificationCenter.defaultCenter removeObserver:self
                                                  name:NSWindowDidChangeOcclusionStateNotification
                                                object:self.window];
  }
  [super viewWillMoveToWindow:newWindow];
}

- (void)windowWillClose:(NSNotification *)notification
{
  [NSApp terminate:nil];
}

- (void)createEngineIfNeeded
{
  if (m_engineCreated || self.window == nil)
    return;
  if (self.bounds.size.width <= 0 || self.bounds.size.height <= 0)
    return;

  CAMetalLayer * layer = (CAMetalLayer *)self.layer;
  if (![layer isKindOfClass:[CAMetalLayer class]])
    return;

  CGFloat const scale = [self backingScale];
  layer.device = MTLCreateSystemDefaultDevice();
  layer.opaque = YES;
  layer.displaySyncEnabled = YES;
  layer.contentsScale = scale;

  m2::PointU const surfaceSize = [self surfaceSizePx];

  m_contextFactory = make_unique_dp<MetalContextFactory>(layer, surfaceSize);

  Framework::DrapeCreationParams p;
  p.m_apiVersion = dp::ApiVersion::Metal;
  p.m_visualScale = scale;
  p.m_surfaceWidth = static_cast<int>(surfaceSize.x);
  p.m_surfaceHeight = static_cast<int>(surfaceSize.y);

  // Position the engine's on-map widgets (scale ruler, compass, copyright).
  m_guiSkin = std::make_unique<gui::Skin>(gui::ResolveGuiSkinFile("default"), static_cast<float>(scale));
  m_guiSkin->Resize(static_cast<int>(surfaceSize.x), static_cast<int>(surfaceSize.y));
  m_guiSkin->ForEach([&p](gui::EWidget widget, gui::Position const & pos) { p.m_widgetsInitInfo[widget] = pos; });

  GetFramework().CreateDrapeEngine(make_ref(m_contextFactory), std::move(p));
  GetFramework().SetRenderingEnabled(nullptr);

  // Track the live map rotation so trackpad-twist deltas apply to the real angle.
  __weak OMMapView * weakSelf = self;
  GetFramework().SetViewportListener([weakSelf](ScreenBase const & screen)
  {
    OMMapView * strongSelf = weakSelf;
    if (strongSelf)
      strongSelf->m_mapAngle.store(screen.GetAngle());
  });

  m_engineCreated = YES;
}

#pragma mark - Resize

- (void)setFrameSize:(NSSize)newSize
{
  [super setFrameSize:newSize];
  // SwiftUI may attach the view to its window before giving it a size; create the engine
  // on the first real size in that case.
  [self createEngineIfNeeded];
  [self updateSurfaceSize];
}

- (void)viewDidChangeBackingProperties
{
  [super viewDidChangeBackingProperties];
  if (!m_engineCreated)
    return;
  CAMetalLayer * layer = (CAMetalLayer *)self.layer;
  CGFloat const scale = [self backingScale];
  layer.contentsScale = scale;
  GetFramework().UpdateVisualScale(scale);
  // The ruler, compass and copyright are laid out by the skin at a fixed scale; rebuild it for this display.
  m_guiSkin = std::make_unique<gui::Skin>(gui::ResolveGuiSkinFile("default"), static_cast<float>(scale));
  [self updateSurfaceSize];
}

- (void)updateSurfaceSize
{
  if (!m_engineCreated)
    return;
  m2::PointU const size = [self surfaceSizePx];
  GetFramework().OnSize(static_cast<int>(size.x), static_cast<int>(size.y));

  if (m_guiSkin)
  {
    m_guiSkin->Resize(static_cast<int>(size.x), static_cast<int>(size.y));
    gui::TWidgetsLayoutInfo layout;
    m_guiSkin->ForEach([&layout](gui::EWidget widget, gui::Position const & pos) { layout[widget] = pos.m_pixelPivot; });
    GetFramework().SetWidgetLayout(std::move(layout));
  }
}

#pragma mark - Input

- (m2::PointD)enginePointForEvent:(NSEvent *)event
{
  NSPoint const p = [self convertPoint:event.locationInWindow fromView:nil];
  CGFloat const scale = [self backingScale];
  return m2::PointD(p.x * scale, p.y * scale);
}

- (void)dispatchTouch:(NSEvent *)event type:(df::TouchEvent::ETouchType)type
{
  if (!m_engineCreated)
    return;
  m2::PointD const pt = [self enginePointForEvent:event];
  df::TouchEvent touchEvent;
  touchEvent.SetTouchType(type);
  df::Touch touch;
  touch.m_location = m2::PointF(static_cast<float>(pt.x), static_cast<float>(pt.y));
  touch.m_id = 0;
  touchEvent.SetFirstTouch(touch);
  GetFramework().TouchEvent(touchEvent);
}

// Option-drag rotates with a mouse (a trackpad twist rotates too); a plain drag pans.
- (void)mouseDown:(NSEvent *)event
{
  m_mouseRotating = (event.modifierFlags & NSEventModifierFlagOption) != 0 && m_engineCreated;
  if (m_mouseRotating)
  {
    m_rotateStartX = [self convertPoint:event.locationInWindow fromView:nil].x;
    m_rotateStartAngle = m_mapAngle.load();
    return;
  }
  [self dispatchTouch:event type:df::TouchEvent::TOUCH_DOWN];
}

- (void)mouseDragged:(NSEvent *)event
{
  if (m_mouseRotating)
  {
    // A full turn for about 600 points of horizontal drag.
    double const dx = [self convertPoint:event.locationInWindow fromView:nil].x - m_rotateStartX;
    GetFramework().Rotate(m_rotateStartAngle + dx * (2 * M_PI / 600.0), false /* isAnim */);
    return;
  }
  [self dispatchTouch:event type:df::TouchEvent::TOUCH_MOVE];
}

- (void)mouseUp:(NSEvent *)event
{
  if (m_mouseRotating)
  {
    m_mouseRotating = NO;
    return;
  }
  [self dispatchTouch:event type:df::TouchEvent::TOUCH_UP];
}

#pragma mark - Context menu

// Right-click (or Control-click): select what's here, like a long press, and offer the common actions.
// The info pane opens for the selection too; the actions work on that place.
- (NSMenu *)menuForEvent:(NSEvent *)event
{
  if (!m_engineCreated)
    return nil;
  place_page::BuildInfo info;
  info.m_source = place_page::BuildInfo::Source::User;
  info.m_mercator = GetFramework().PtoG([self enginePointForEvent:event]);
  info.m_isLongTap = true;
  GetFramework().BuildAndSetPlacePageInfo(info);
  if (!GetFramework().HasPlacePageInfo())
    return nil;

  NSMenu * menu = [[NSMenu alloc] initWithTitle:@""];
  auto const add = [&](NSString * title, SEL action) {
    NSMenuItem * item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
  };
  add(@"Add Bookmark", @selector(contextAddBookmark:));
  [menu addItem:NSMenuItem.separatorItem];
  add(@"Route From Here", @selector(contextRouteFrom:));
  add(@"Add Stop", @selector(contextAddStop:));
  add(@"Route To Here", @selector(contextRouteTo:));
  [menu addItem:NSMenuItem.separatorItem];
  add(@"Copy Coordinates", @selector(contextCopyCoordinates:));
  return menu;
}

- (void)contextAddBookmark:(id)sender
{
  [OMBookmarksHelper addBookmarkForCurrentPlace];
  [NSNotificationCenter.defaultCenter postNotificationName:@"omBookmarkItemsChanged" object:nil];
}

- (void)contextRouteFrom:(id)sender { [OMRoutingHelper setStartForCurrentPlace]; }
- (void)contextAddStop:(id)sender { [OMRoutingHelper addStopBeforeFinishForCurrentPlace]; }
- (void)contextRouteTo:(id)sender { [OMRoutingHelper setFinishForCurrentPlace]; }

- (void)contextCopyCoordinates:(id)sender
{
  if (!GetFramework().HasPlacePageInfo())
    return;
  auto const ll = GetFramework().GetCurrentPlacePageInfo().GetLatLon();
  [NSPasteboard.generalPasteboard clearContents];
  [NSPasteboard.generalPasteboard setString:[NSString stringWithFormat:@"%.6f, %.6f", ll.m_lat, ll.m_lon]
                                    forType:NSPasteboardTypeString];
}

- (void)scrollWheel:(NSEvent *)event
{
  if (!m_engineCreated)
    return;
  CGFloat const w = self.bounds.size.width;
  CGFloat const h = self.bounds.size.height;
  if (w <= 0 || h <= 0)
    return;
  // A line-step mouse wheel zooms around the pointer, matching the Qt app's step
  // (about 12% per notch). Trackpads and other precise devices pan with two fingers;
  // pinch handles their zoom.
  if (!event.hasPreciseScrollingDeltas)
  {
    double const lines = static_cast<double>(event.scrollingDeltaY);
    if (lines != 0)
      GetFramework().Scale(std::exp(lines / 9.0), [self enginePointForEvent:event], false);
    return;
  }
  double const factorX = static_cast<double>(event.scrollingDeltaX) / static_cast<double>(w);
  double const factorY = -static_cast<double>(event.scrollingDeltaY) / static_cast<double>(h);
  GetFramework().Move(factorX, factorY, false);
}

- (void)magnifyWithEvent:(NSEvent *)event
{
  if (!m_engineCreated)
    return;
  m2::PointD const pt = [self enginePointForEvent:event];
  GetFramework().Scale(1.0 + event.magnification, pt, false);
}

- (void)rotateWithEvent:(NSEvent *)event
{
  if (!m_engineCreated)
    return;
  // Two-finger trackpad twist. event.rotation is the per-event delta in degrees;
  // negate so the map turns the same way the fingers twist.
  double const deltaRadians = event.rotation * M_PI / 180.0;
  GetFramework().Rotate(m_mapAngle.load() - deltaRadians, false /* isAnim */);
}

@end
