// Copyright 2023 Sony Interactive Entertainment.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
// Ported to Zig for Lenore and changed.

const std = @import("std");

// Bend's tuning values, their recommended starting points by default.
pub const Settings = struct {
    enabled: bool = false,
    // How thick each pixel is taken to be as a caster, as a share of its
    // depth value: with reversed depth about that share of its distance.
    surface_thickness: f32 = 0.005,
    // The depth difference, as a share, past which two neighbours are an
    // edge and are not interpolated between.
    bilinear_threshold: f32 = 0.02,
    // How sharply a sample's depth match turns into shadow; at least 1.
    contrast: f32 = 4,
    // An edge pixel casts nothing. Bend advise it for scenes of large flat
    // surfaces seen at grazing angles, whose false edges otherwise cast
    // stripes, at the price of thinner shadows from thin casters.
    ignore_edges: bool = false,
};

pub const Dispatch = struct {
    wave_count: [3]u32 = .{ 0, 0, 0 },
    wave_offset: [2]i32 = .{ 0, 0 },
};

pub const DispatchList = struct {
    light_coordinate: [4]f32 = .{ 0, 0, 0, 0 },
    dispatches: [8]Dispatch = @splat(.{}),
    count: usize = 0,
};

// Bend's D3D convention matches camera.zig: clip Y up, depth in [0, 1].
// The Vulkan backend flips clip Y before rasterisation. Callers using that
// device matrix must undo its Y flip before passing the homogeneous light.
// Bounds are [0, viewport] for the full screen; the waves extend beyond them.
pub fn buildDispatchList(light: [4]f32, viewport: [2]i32, minimum: [2]i32, maximum: [2]i32) DispatchList {
    @setFloatMode(.strict);
    const wave: i32 = 64;
    var result: DispatchList = .{};
    var w = light[3];
    const limit: f32 = 0.000002 * 64;
    if (w >= 0 and w < limit) w = limit else if (w < 0 and w > -limit) w = -limit;
    result.light_coordinate = .{
        ((light[0] / w) * 0.5 + 0.5) * @as(f32, @floatFromInt(viewport[0])),
        ((light[1] / w) * -0.5 + 0.5) * @as(f32, @floatFromInt(viewport[1])),
        if (light[3] == 0) 0 else light[2] / light[3],
        if (light[3] > 0) 1 else -1,
    };
    const xy: [2]i32 = .{ @intFromFloat(result.light_coordinate[0] + 0.5), @intFromFloat(result.light_coordinate[1] + 0.5) };
    const biased = [4]i32{ minimum[0] - xy[0], -(maximum[1] - xy[1]), maximum[0] - xy[0], -(minimum[1] - xy[1]) };
    for (0..4) |q| {
        const vertical = q == 0 or q == 3;
        const bounds = [4]i32{
            @divTrunc(@max(0, if (q & 1 != 0) biased[0] else -biased[2]), wave),
            @divTrunc(@max(0, if (q & 2 != 0) biased[1] else -biased[3]), wave),
            @divTrunc(@max(0, (if (q & 1 != 0) biased[2] else -biased[0]) + wave * @as(i32, if (vertical) 1 else 2) - 1), wave),
            @divTrunc(@max(0, (if (q & 2 != 0) biased[3] else -biased[1]) + wave * @as(i32, if (vertical) 2 else 1) - 1), wave),
        };
        if (bounds[2] <= bounds[0] or bounds[3] <= bounds[1]) continue;
        const at = result.count;
        result.count += 1;
        const d = &result.dispatches[at];
        d.* = .{
            .wave_count = .{ 64, @intCast(bounds[2] - bounds[0]), @intCast(bounds[3] - bounds[1]) },
            .wave_offset = .{
                (if (q & 1 != 0) bounds[0] else -bounds[2]) + @as(i32, if (q == 2 or q == 3) 1 else 0),
                (if (q & 2 != 0) -bounds[3] else bounds[1]) + @as(i32, if (q == 1 or q == 3) 1 else 0),
            },
        };
        const delta = @divTrunc((switch (q) {
            0 => biased[0] - biased[1],
            1 => biased[2] + biased[1],
            2 => -biased[0] - biased[3],
            else => -biased[2] + biased[3],
        }) + wave - 1, wave);
        if (delta > 0) {
            const second = result.count;
            result.count += 1;
            const d2 = &result.dispatches[second];
            d2.* = d.*;
            const amount: u32 = @intCast(delta);
            switch (q) {
                0 => {
                    d2.wave_count[2] = @min(d.wave_count[2], amount);
                    d.wave_count[2] -= d2.wave_count[2];
                    d2.wave_offset[1] = d.wave_offset[1] + @as(i32, @intCast(d.wave_count[2]));
                    d2.wave_offset[0] -= 1;
                    d2.wave_count[1] += 1;
                },
                1 => {
                    d2.wave_count[1] = @min(d.wave_count[1], amount);
                    d.wave_count[1] -= d2.wave_count[1];
                    d2.wave_offset[0] = d.wave_offset[0] + @as(i32, @intCast(d.wave_count[1]));
                    d2.wave_count[2] += 1;
                },
                2 => {
                    d2.wave_count[1] = @min(d.wave_count[1], amount);
                    d.wave_count[1] -= d2.wave_count[1];
                    d.wave_offset[0] += @intCast(d2.wave_count[1]);
                    d2.wave_count[2] += 1;
                    d2.wave_offset[1] -= 1;
                },
                else => {
                    d2.wave_count[2] = @min(d.wave_count[2], amount);
                    d.wave_count[2] -= d2.wave_count[2];
                    d.wave_offset[1] += @intCast(d2.wave_count[2]);
                    d2.wave_count[1] += 1;
                },
            }
            if (d2.wave_count[1] == 0 or d2.wave_count[2] == 0) {
                result.count -= 1;
                d2.* = result.dispatches[result.count];
            }
            if (d.wave_count[1] == 0 or d.wave_count[2] == 0) {
                result.count -= 1;
                d.* = result.dispatches[result.count];
            }
        }
    }
    for (result.dispatches[0..result.count]) |*d| {
        d.wave_offset[0] *= wave;
        d.wave_offset[1] *= wave;
    }
    return result;
}
