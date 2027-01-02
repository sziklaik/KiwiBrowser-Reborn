// Copyright 2014 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "ui/android/overscroll_refresh.h"

#include <cmath>

#include "base/check.h"
#include "cc/input/overscroll_behavior.h"
#include "ui/android/overscroll_refresh_handler.h"
#include "ui/gfx/geometry/point_f.h"

namespace ui {
namespace {

// Navigation may start only within 30 degrees of the horizontal axis.
constexpr float kWeightAngle30 = 1.73f;

}  // namespace

OverscrollRefresh::OverscrollRefresh(OverscrollRefreshHandler* handler,
                                     float edge_width)
    : edge_width_(edge_width), handler_(handler) {
  DCHECK(handler);
}

OverscrollRefresh::OverscrollRefresh()
    : edge_width_(kDefaultNavigationEdgeWidth), handler_(nullptr) {}

OverscrollRefresh::~OverscrollRefresh() = default;

void OverscrollRefresh::Reset() {
  scroll_consumption_state_ = DISABLED;
  cumulative_scroll_ = gfx::Vector2dF();
  handler_->PullReset();
}

void OverscrollRefresh::OnScrollBegin(const gfx::PointF& pos) {
  ReleaseWithoutActivation();
  scroll_begin_x_ = pos.x();
  scroll_begin_y_ = pos.y();
  if (viewport_width_ > 0 &&
      (pos.x() < edge_width_ || viewport_width_ - pos.x() < edge_width_)) {
    scroll_consumption_state_ = AWAITING_SCROLL_UPDATE_ACK;
  }
}

void OverscrollRefresh::OnScrollEnd(const gfx::Vector2dF&) {
  Release(true);
}

void OverscrollRefresh::OnOverscrolled(const cc::OverscrollBehavior& behavior) {
  if (!IsAwaitingScrollUpdateAck())
    return;
  const float dx = cumulative_scroll_.x();
  const float dy = cumulative_scroll_.y();
  if (behavior.x != cc::OverscrollBehavior::Type::kAuto ||
      std::abs(dy) * kWeightAngle30 >= std::abs(dx)) {
    Reset();
    return;
  }
  scroll_consumption_state_ =
      handler_->PullStart(OverscrollAction::HISTORY_NAVIGATION,
                          scroll_begin_x_, scroll_begin_y_, dx < 0)
          ? ENABLED
          : DISABLED;
}

bool OverscrollRefresh::WillHandleScrollUpdate(
    const gfx::Vector2dF& scroll_delta) {
  if (IsAwaitingScrollUpdateAck()) {
    cumulative_scroll_.Add(scroll_delta);
    if (std::abs(cumulative_scroll_.y()) > std::abs(cumulative_scroll_.x()))
      scroll_consumption_state_ = DISABLED;
  }
  if (!IsActive())
    return false;
  handler_->PullUpdate(scroll_delta.x(), scroll_delta.y());
  return true;
}

void OverscrollRefresh::ReleaseWithoutActivation() {
  Release(false);
}

bool OverscrollRefresh::IsActive() const {
  return scroll_consumption_state_ == ENABLED;
}

bool OverscrollRefresh::IsAwaitingScrollUpdateAck() const {
  return scroll_consumption_state_ == AWAITING_SCROLL_UPDATE_ACK;
}

void OverscrollRefresh::OnFrameUpdated(const gfx::SizeF& viewport_size,
                                       const gfx::PointF&,
                                       bool) {
  viewport_width_ = viewport_size.width();
}

void OverscrollRefresh::Release(bool allow_navigation) {
  if (IsActive())
    handler_->PullRelease(allow_navigation);
  scroll_consumption_state_ = DISABLED;
  cumulative_scroll_ = gfx::Vector2dF();
}

}  // namespace ui
