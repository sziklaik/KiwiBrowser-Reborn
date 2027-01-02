// Copyright 2027 Kiwi Browser Reborn contributors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef KIWI_ISOLATED_WORLDS_H_
#define KIWI_ISOLATED_WORLDS_H_

#include "content/public/common/isolated_world_ids.h"

namespace kiwi {

// Offsets 1 through 6 belong to the upstream embedder. These two offsets
// must also be reserved before the extension world range in both languages.
inline constexpr int kActionWorld = content::ISOLATED_WORLD_ID_CONTENT_END + 7;
inline constexpr int kPageWorld = content::ISOLATED_WORLD_ID_CONTENT_END + 8;
static_assert(kPageWorld < content::ISOLATED_WORLD_ID_MAX);

}  // namespace kiwi

#endif  // KIWI_ISOLATED_WORLDS_H_
