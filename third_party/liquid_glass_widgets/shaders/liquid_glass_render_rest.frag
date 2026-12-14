// Copyright 2025, Tim Lehmann for whynotmake.it
// Copyright 2026, Sebastian Degenaar for pixel-innovations.com (liquid_glass_widgets)
//
// SPDX-License-Identifier: MIT
//
// Final render pass for glass at rest without a frost, see LGR_RESTING in
// liquid_glass_render.glsl.

#version 460 core

#define LGR_RESTING 1
#define LGR_RESTING_CLEAR 1

#include "liquid_glass_render.glsl"
