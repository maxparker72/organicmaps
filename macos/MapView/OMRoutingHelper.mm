#import "OMRoutingHelper.h"

#import <CoreApi/DurationFormatter.h>
#include <CoreApi/Framework.h>

#include "map/place_page_info.hpp"
#include "map/routing_manager.hpp"
#include "map/routing_mark.hpp"

#include "routing/router.hpp"
#include "routing/routing_callbacks.hpp"
#include "routing/routing_session.hpp"

#include "platform/distance.hpp"

namespace
{
routing::RouterType ToRouterType(OMRouterType t)
{
  switch (t)
  {
  case OMRouterTypeCar: return routing::RouterType::Vehicle;
  case OMRouterTypePedestrian: return routing::RouterType::Pedestrian;
  case OMRouterTypeBicycle: return routing::RouterType::Bicycle;
  case OMRouterTypeTransit: return routing::RouterType::Transit;
  case OMRouterTypeRuler: return routing::RouterType::Ruler;
  }
  return routing::RouterType::Vehicle;
}

OMRouterType FromRouterType(routing::RouterType t)
{
  switch (t)
  {
  case routing::RouterType::Vehicle: return OMRouterTypeCar;
  case routing::RouterType::Pedestrian: return OMRouterTypePedestrian;
  case routing::RouterType::Bicycle: return OMRouterTypeBicycle;
  case routing::RouterType::Transit: return OMRouterTypeTransit;
  case routing::RouterType::Ruler: return OMRouterTypeRuler;
  case routing::RouterType::Count: return OMRouterTypeCar;
  }
  return OMRouterTypeCar;
}

OMRoutePointKind FromMarkType(RouteMarkType t)
{
  switch (t)
  {
  case RouteMarkType::Start: return OMRoutePointKindStart;
  case RouteMarkType::Intermediate: return OMRoutePointKindIntermediate;
  case RouteMarkType::Finish: return OMRoutePointKindFinish;
  }
  return OMRoutePointKindIntermediate;
}

RouteMarkType ToMarkType(OMRoutePointKind k)
{
  switch (k)
  {
  case OMRoutePointKindStart: return RouteMarkType::Start;
  case OMRoutePointKindIntermediate: return RouteMarkType::Intermediate;
  case OMRoutePointKindFinish: return RouteMarkType::Finish;
  }
  return RouteMarkType::Intermediate;
}

void AddCurrentPlaceAsPoint(OMRoutePointKind kind)
{
  auto & f = GetFramework();
  if (!f.HasPlacePageInfo())
    return;
  auto const & info = f.GetCurrentPlacePageInfo();

  RouteMarkData data;
  data.m_title = info.GetTitle();
  data.m_position = info.GetMercator();
  data.m_pointType = ToMarkType(kind);
  if (kind == OMRoutePointKindIntermediate)
    data.m_intermediateIndex = f.GetRoutingManager().GetRoutePointsCount();
  f.GetRoutingManager().AddRoutePoint(std::move(data), false /* optimize */);
}
}  // namespace

namespace
{
NSString * L(char const * key) { return NSLocalizedString(@(key), @""); }

// The same messages iOS shows for each failure (MWMAlert / MWMDefaultAlert).
NSString * RoutingErrorMessage(routing::RouterResultCode code, storage::CountriesSet const & absentCountries)
{
  using routing::RouterResultCode;
  switch (code)
  {
  case RouterResultCode::NoCurrentPosition:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_routing_error_location_not_found"),
                                      L("dialog_routing_location_turn_wifi")];
  case RouterResultCode::StartPointNotFound:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_routing_start_not_determined"),
                                      L("dialog_routing_select_closer_start")];
  case RouterResultCode::EndPointNotFound:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_routing_end_not_determined"),
                                      L("dialog_routing_select_closer_end")];
  case RouterResultCode::IntermediatePointNotFound:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_routing_intermediate_not_determined"),
                                      L("dialog_routing_change_intermediate")];
  case RouterResultCode::PointsInDifferentMWM: return L("routing_failed_cross_mwm_building");
  case RouterResultCode::TransitRouteNotFoundNoNetwork: return L("transit_not_found");
  case RouterResultCode::TransitRouteNotFoundTooLongPedestrian:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_pedestrian_route_is_long_header"),
                                      L("dialog_pedestrian_route_is_long_message")];
  case RouterResultCode::FileTooOld:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_routing_download_files"),
                                      L("dialog_routing_download_and_update_all")];
  case RouterResultCode::NeedMoreMaps:
  {
    // Name the maps to download (Download Maps finds them by name).
    auto & storage = GetFramework().GetStorage();
    NSMutableArray<NSString *> * names = [NSMutableArray array];
    for (auto const & countryId : absentCountries)
    {
      storage::NodeAttrs attrs;
      storage.GetNodeAttrs(countryId, attrs);
      [names addObject:@(attrs.m_nodeLocalName.c_str())];
    }
    [names sortUsingSelector:@selector(localizedStandardCompare:)];
    return names.count ? [NSString stringWithFormat:@"%@: %@", L("dialog_routing_download_files"),
                                                    [names componentsJoinedByString:@", "]]
                       : L("dialog_routing_download_files");
  }
  case RouterResultCode::InternalError:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_routing_system_error"), L("dialog_routing_try_again")];
  case RouterResultCode::RouteNotFound:
  case RouterResultCode::RouteNotFoundRedressRouteError:
  default:
    return [NSString stringWithFormat:@"%@. %@", L("dialog_routing_unable_locate_route"),
                                      L("dialog_routing_change_start_or_end")];
  }
}
}  // namespace

@implementation OMRoutePoint
@end

@implementation OMRoutingHelper

+ (instancetype)shared
{
  static OMRoutingHelper * instance;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ instance = [[OMRoutingHelper alloc] init]; });
  return instance;
}

- (instancetype)init
{
  self = [super init];
  if (self)
  {
    __weak OMRoutingHelper * weakSelf = self;
    GetFramework().GetRoutingManager().SetRouteBuildingListener(
        [weakSelf](routing::RouterResultCode code, storage::CountriesSet const & absentCountries)
    {
      // HasWarnings still built a route, as on iOS. Cancelled ends the build without an error to show.
      BOOL const success = code == routing::RouterResultCode::NoError || code == routing::RouterResultCode::HasWarnings;
      BOOL const cancelled = code == routing::RouterResultCode::Cancelled;
      dispatch_async(dispatch_get_main_queue(), ^{
        NSString * message = success || cancelled ? nil : RoutingErrorMessage(code, absentCountries);
        [weakSelf.delegate routingDidFinishBuilding:success message:message];
      });
    });
  }
  return self;
}

#pragma mark - Router type

+ (void)setRouterType:(OMRouterType)type
{
  GetFramework().GetRoutingManager().SetRouter(ToRouterType(type));
}

+ (OMRouterType)routerType
{
  return FromRouterType(GetFramework().GetRoutingManager().GetLastUsedRouter());
}

#pragma mark - Add points from current place

+ (void)setStartForCurrentPlace
{
  // AddRoutePoint replaces the existing start itself; removing it here first would drop a stop.
  AddCurrentPlaceAsPoint(OMRoutePointKindStart);
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

+ (void)setFinishForCurrentPlace
{
  AddCurrentPlaceAsPoint(OMRoutePointKindFinish);
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

+ (void)prependForCurrentPlace
{
  auto & f = GetFramework();
  if (!f.HasPlacePageInfo())
    return;
  auto const & info = f.GetCurrentPlacePageInfo();
  auto & rm = f.GetRoutingManager();

  RouteMarkData newPoint;
  newPoint.m_title = info.GetTitle();
  newPoint.m_position = info.GetMercator();
  newPoint.m_pointType = RouteMarkType::Start;

  bool hasStart = false, hasFinish = false;
  for (auto const & p : rm.GetRoutePoints())
  {
    hasStart |= p.m_pointType == RouteMarkType::Start;
    hasFinish |= p.m_pointType == RouteMarkType::Finish;
  }
  if (hasStart && hasFinish)
  {
    // Append as the last stop, then move it to the front; the old start becomes the first stop.
    newPoint.m_pointType = RouteMarkType::Intermediate;
    rm.AddRoutePoint(std::move(newPoint), false /* optimize */);
    rm.MoveRoutePoint(rm.GetRoutePointsCount() - 2, 0);
  }
  else
  {
    // With only a start, it becomes the finish so the new point can take its place.
    if (hasStart)
      rm.MoveRoutePoint(0, 1);
    rm.AddRoutePoint(std::move(newPoint), false /* optimize */);
  }
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

namespace
{
// Shared body for "add stop" — preserves start/finish; new point lands as an
// intermediate at `targetIndex`, or fills the start/finish slot if missing.
// AddRoutePoint always appends intermediates before the finish (and optimize = true would re-sort them),
// so the stop is moved to `targetIndex` afterwards.
void AddStopForCurrentPlaceAt(size_t targetIndex)
{
  auto & f = GetFramework();
  if (!f.HasPlacePageInfo())
    return;
  auto const & info = f.GetCurrentPlacePageInfo();
  auto & rm = f.GetRoutingManager();

  RouteMarkData data;
  data.m_title = info.GetTitle();
  data.m_position = info.GetMercator();

  auto const cppPoints = rm.GetRoutePoints();
  bool hasStart = false, hasFinish = false;
  for (auto const & p : cppPoints)
  {
    if (p.m_pointType == RouteMarkType::Start) hasStart = true;
    else if (p.m_pointType == RouteMarkType::Finish) hasFinish = true;
  }

  if (!hasStart)
  {
    data.m_pointType = RouteMarkType::Start;
  }
  else if (!hasFinish)
  {
    data.m_pointType = RouteMarkType::Finish;
  }
  else
  {
    data.m_pointType = RouteMarkType::Intermediate;
    size_t const appended = cppPoints.size() - 2;
    rm.AddRoutePoint(std::move(data), false /* optimize */);
    if (targetIndex < appended)
      rm.MoveRoutePoint(1 + appended, 1 + targetIndex);
    return;
  }
  rm.AddRoutePoint(std::move(data), false /* optimize */);
}
}  // namespace

+ (void)addStopBeforeFinishForCurrentPlace
{
  auto const & rm = GetFramework().GetRoutingManager();
  size_t intermediateCount = 0;
  for (auto const & p : rm.GetRoutePoints())
    if (p.m_pointType == RouteMarkType::Intermediate)
      ++intermediateCount;
  AddStopForCurrentPlaceAt(intermediateCount);
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

+ (void)addStopAfterStartForCurrentPlace
{
  AddStopForCurrentPlaceAt(0);
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

+ (void)appendForCurrentPlace
{
  auto & f = GetFramework();
  if (!f.HasPlacePageInfo())
    return;
  auto const & info = f.GetCurrentPlacePageInfo();
  auto & rm = f.GetRoutingManager();

  RouteMarkData data;
  data.m_title = info.GetTitle();
  data.m_position = info.GetMercator();

  auto const cppPoints = rm.GetRoutePoints();
  bool hasStart = false, hasFinish = false;
  for (auto const & p : cppPoints)
  {
    if (p.m_pointType == RouteMarkType::Start) hasStart = true;
    if (p.m_pointType == RouteMarkType::Finish) hasFinish = true;
  }

  if (!hasStart)
  {
    data.m_pointType = RouteMarkType::Start;
    rm.AddRoutePoint(std::move(data), false /* optimize */);
  }
  else if (!hasFinish)
  {
    data.m_pointType = RouteMarkType::Finish;
    rm.AddRoutePoint(std::move(data), false /* optimize */);
  }
  else
  {
    // Last-added becomes the new finish; current finish demotes to intermediate.
    data.m_pointType = RouteMarkType::Finish;
    rm.ContinueRouteToPoint(std::move(data));
  }

  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

#pragma mark - Query

+ (NSArray<OMRoutePoint *> *)points
{
  auto const cppPoints = GetFramework().GetRoutingManager().GetRoutePoints();
  NSMutableArray<OMRoutePoint *> * result = [NSMutableArray arrayWithCapacity:cppPoints.size()];
  for (auto const & p : cppPoints)
  {
    OMRoutePoint * point = [[OMRoutePoint alloc] init];
    point.title = @(p.m_title.c_str());
    auto const ll = mercator::ToLatLon(p.m_position);
    point.latitude = ll.m_lat;
    point.longitude = ll.m_lon;
    point.kind = FromMarkType(p.m_pointType);
    point.intermediateIndex = static_cast<NSInteger>(p.m_intermediateIndex);
    [result addObject:point];
  }
  return result;
}

+ (BOOL)isRouteBuilt { return GetFramework().GetRoutingManager().IsRouteBuilt(); }
+ (BOOL)isRouteBuilding { return GetFramework().GetRoutingManager().IsRouteBuilding(); }

+ (NSString *)totalDistanceString
{
  auto const & rm = GetFramework().GetRoutingManager();
  if (!rm.IsRouteBuilt())
    return nil;
  auto const * route = rm.RoutingSession().GetRoute();
  if (route == nullptr)
    return nil;
  return @(platform::Distance::CreateFormatted(route->GetTotalDistanceMeters()).ToString().c_str());
}

+ (NSString *)totalDurationString
{
  auto const & rm = GetFramework().GetRoutingManager();
  if (!rm.IsRouteBuilt())
    return nil;
  auto const * route = rm.RoutingSession().GetRoute();
  if (route == nullptr)
    return nil;
  return [DurationFormatter routingDurationStringFromTimeInterval:route->GetTotalTimeSec()];
}

#pragma mark - Actions

+ (void)removePoint:(OMRoutePoint *)point
{
  GetFramework().GetRoutingManager().RemoveRoutePoint(ToMarkType(point.kind),
                                                      static_cast<size_t>(point.intermediateIndex));
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

+ (void)movePointFrom:(NSInteger)fromIndex to:(NSInteger)toIndex
{
  if (fromIndex == toIndex)
    return;
  GetFramework().GetRoutingManager().MoveRoutePoint(static_cast<size_t>(fromIndex),
                                                    static_cast<size_t>(toIndex));
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

+ (void)build
{
  GetFramework().GetRoutingManager().BuildRoute();
}

+ (void)closeRoute
{
  GetFramework().GetRoutingManager().CloseRouting(false /* removeRoutePoints */);
}

+ (void)clear
{
  auto & rm = GetFramework().GetRoutingManager();
  rm.RemoveRoutePoints();
  rm.CloseRouting(false /* removeRoutePoints */);
  [[OMRoutingHelper shared].delegate routingDidUpdate];
}

+ (MWMTrackID)saveAsTrack
{
  auto const trackId = GetFramework().GetRoutingManager().SaveRoute();
  return trackId == kml::kInvalidTrackId ? 0 : static_cast<MWMTrackID>(trackId);
}

@end
