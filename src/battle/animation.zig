const std = @import("std");
const zhu = @import("zhu");
const State = @import("State.zig");

const Vector2 = zhu.Vector2;
const Color = zhu.Color;
const pi = std.math.pi;
const Motion = enum { attack, cast, item, escape };

const Timing = struct {
    motion: Motion,
    impact: f32,
    duration: f32,

    fn forAction(action: State.Action) Timing {
        const attack: Timing = .{ .motion = .attack, .impact = 0.22, .duration = 0.72 };
        const cast: Timing = .{
            .motion = .cast,
            .impact = 0.92 * 0.55,
            .duration = 0.92,
        };
        return switch (action) {
            .attack => attack,
            .skill => |skill| switch (skill.id) {
                .attack, .bash => attack,
                .fire_1, .thunder_1 => .{
                    .motion = .cast,
                    .impact = 0.46,
                    .duration = 0.92,
                },
                .heal_1 => .{ .motion = .cast, .impact = 0.42, .duration = 0.84 },
                .poison_spit => cast,
            },
            .guard => cast,
            .item => .{ .motion = .item, .impact = 0.16, .duration = 0.46 },
            .escape => .{ .motion = .escape, .impact = 0.16, .duration = 0.46 },
        };
    }
};

const Timeline = struct {
    timing: Timing,
    result: State.Result,
    forward: Vector2,
    elapsed: f32 = 0,

    fn targetFor(self: Timeline, side: State.Side, index: usize) ?State.Result.Target {
        const target = self.result.target orelse return null;
        if (target.side != side or target.index != index) return null;
        return target;
    }
};

var current: ?Timeline = null;
// 血条在动作结束后仍可继续显示，选中目标时保持不透明。
var barTime: [State.maxMonsters]f32 = @splat(0);
const fadeTime = 0.35;

pub fn enter() void {
    current = null;
    barTime = @splat(0);
}

pub fn active() bool {
    return current != null;
}

pub fn begin(state: *const State, result: State.Result) void {
    const actor = state.order()[state.currentTurn];
    var timing = Timing.forAction(result.action);
    var forward = Vector2.xy(if (actor.side == .party) -14 else 14, 0);
    if (result.target) |target| {
        if (target.hpChange != 0) {
            timing.duration = @max(timing.duration, timing.impact + 0.85);
        }
        if (target.side != actor.side or target.index != actor.index) {
            const from = position(state, actor.side, actor.index);
            const delta = position(state, target.side, target.index).sub(from);
            const distance = delta.length();
            var step: f32 = 14;
            if (timing.motion == .attack) {
                step = std.math.clamp(distance * 0.34, 18, 64);
            }
            forward = delta.scale(step / distance);
        }
    }
    current = .{ .timing = timing, .result = result, .forward = forward };
}

pub fn updateBar(index: usize, delta: f32, selected: bool) void {
    const time = &barTime[index];
    time.* = @max(0, time.* - delta);
    if (selected) time.* = @max(time.*, fadeTime);
}

// 只在动作结束的那一帧交回行动结果。
pub fn update(delta: f32) ?State.Result {
    const timeline = if (current) |*value| value else return null;
    const impact = timeline.timing.impact;
    const before = timeline.elapsed;
    timeline.elapsed += delta;
    if (before < impact and timeline.elapsed >= impact) {
        if (timeline.result.target) |target| {
            if (target.side == .enemy and target.hpChange != 0) {
                barTime[target.index] = 2 + fadeTime;
            }
        }
    }
    if (timeline.elapsed < timeline.timing.duration) return null;
    const result = timeline.result;
    current = null;
    return result;
}

// 结算已写入真实 HP，命中前只有目标需要回显旧值。
pub fn hp(state: *const State, side: State.Side, index: usize) i32 {
    const value = state.hp(side, index);
    const timeline = current orelse return value;
    if (timeline.elapsed >= timeline.timing.impact) return value;
    const target = timeline.targetFor(side, index) orelse return value;
    return value - target.hpChange;
}

const Pose = struct {
    offset: Vector2 = .zero,
    scale: f32 = 1,
    rotation: f32 = 0,
    color: Color = .white,
    extraTint: ?Color = null,

    fn move(self: *Pose, timeline: Timeline) void {
        const elapsed = timeline.elapsed;
        const t = elapsed / timeline.timing.duration;
        const pulse = @sin(t * pi);
        const forward = timeline.forward;
        switch (timeline.timing.motion) {
            .attack => {
                const impact = timeline.timing.impact;
                const windup = impact - 0.14;
                if (elapsed <= windup) {
                    const amount = zhu.ease.smoothstep(elapsed / windup);
                    self.offset = forward.scale(-0.2 * amount);
                    self.scale += 0.015 * amount;
                } else if (elapsed <= impact) {
                    const amount = zhu.ease.smoothstep((elapsed - windup) / 0.14);
                    const jump = @sin(amount * pi);
                    self.offset = forward.scale(1.2 * amount - 0.2).addY(-8 * jump);
                    self.scale += 0.03 * jump;
                } else if (elapsed < impact + 0.2) {
                    const amount = zhu.ease.smoothstep((elapsed - impact) / 0.2);
                    self.offset = forward.scale(1 - amount);
                }
            },
            .cast => {
                const step = @min(t / 0.30, (1 - t) / 0.24);
                self.offset = forward.scale(zhu.applyEase(.smoothstep, step));
                self.offset.y -= 2 * pulse;
                self.scale += 0.018 * pulse;
                self.extraTint = .rgb(20, 13, 46);
            },
            .item => {
                self.offset.y = -4 * pulse;
                self.scale += 0.035 * pulse;
            },
            .escape => {
                self.offset.x = if (timeline.result.escaped) 36 * t else 16 * pulse;
                self.scale += 0.035 * pulse;
            },
        }
    }
};

pub fn pose(state: *const State, side: State.Side, index: usize) Pose {
    var result: Pose = .{};
    var fall: f32 = 1;
    var flash = false;
    if (current) |timeline| {
        const actor = state.order()[state.currentTurn];
        if (actor.side == side and actor.index == index) {
            result.move(timeline);
        }
        if (timeline.targetFor(side, index)) |target| {
            const impact = timeline.timing.impact;
            const t = (timeline.elapsed - impact) / 0.30;
            if (t >= 0 and t <= 1 and (target.hpChange < 0 or target.addedStatus)) {
                const direction: f32 = if (@sin(t * pi * 10) >= 0) 1 else -1;
                result.offset.x += direction * (1 - t) * 7;
                flash = true;
            }
            const start = @max(0.36, impact);
            const duration = timeline.timing.duration - start;
            fall = zhu.applyEase(.smoothstep, (timeline.elapsed - start) / duration);
        }
    }
    if (hp(state, side, index) <= 0) {
        result.offset.y += 10 * fall;
        result.rotation = pi / 2.0 * fall;
        const base = if (flash) Color.rgb(151, 64, 73) else Color.rgb(115, 122, 140);
        result.color = base.scaleAlpha(0.65 * (1 - 0.62 * fall));
    } else if (flash) {
        result.color = .rgb(255, 133, 133);
        result.extraTint = .rgb(82, 0, 0);
    }
    return result;
}

pub fn drawBar(state: *const State, index: usize, top: Vector2, selected: bool) void {
    if (!selected and barTime[index] <= 0) return;
    const alpha = if (selected) 1 else @min(1, barTime[index] / fadeTime);
    const maxHp: f32 = @floatFromInt(state.enemyTroop.enemy().stats.mhp);
    const value: f32 = @floatFromInt(hp(state, .enemy, index));
    var ratio = value / maxHp;
    if (current) |timeline| {
        const sinceHit = timeline.elapsed - timeline.timing.impact;
        if (sinceHit >= 0) {
            if (timeline.targetFor(.enemy, index)) |target| {
                const change: f32 = @floatFromInt(target.hpChange);
                const diff = change / maxHp;
                const step = sinceHit * 10;
                ratio += std.math.clamp(diff, -step, step) - diff;
            }
        }
    }
    const rect = zhu.Rect.init(top.add(.xy(-16, -5)), .xy(32, 5));
    var border = Color.rgba(5, 8, 10, 217);
    if (selected) border = .rgb(255, 235, 122);
    zhu.batch.drawShape(rect, .{ .color = border.scaleAlpha(alpha) });
    var fill = rect.pad(.all(1));
    const background = Color.rgba(5, 6, 8, 158);
    zhu.batch.drawShape(fill, .{ .color = background.scaleAlpha(alpha) });
    if (ratio <= 0) return;
    fill.size.x *= ratio;
    var color = Color.rgb(56, 219, 82);
    if (ratio <= 0.5) color = .rgb(250, 199, 56);
    if (ratio <= 0.25) color = .rgb(242, 46, 36);
    zhu.batch.drawShape(fill, .{ .color = color.scaleAlpha(alpha) });
}

pub fn drawPopup(state: *const State) void {
    const timeline = current orelse return;
    const target = timeline.result.target orelse return;
    const elapsed = timeline.elapsed - timeline.timing.impact;
    if (target.hpChange == 0 or elapsed < 0) return;
    const heal = target.hpChange > 0;
    const duration: f32 = if (heal) 0.75 else 0.85;
    if (elapsed >= duration) return;
    const t = elapsed / duration;
    const rise: f32 = if (heal) 28 else 36;
    const fade: f32 = if (heal) 0.60 else 0.65;
    const alpha = 1 - zhu.applyEase(.smoothstep, (t - fade) / (1 - fade));
    const peak: f32 = if (heal) 1.14 else 1.24;
    var scale: f32 = undefined;
    if (elapsed < 0.12) {
        scale = std.math.lerp(0.78, peak, zhu.ease.smoothstep(elapsed / 0.12));
    } else {
        const settle = (elapsed - 0.12) / (duration - 0.12);
        scale = std.math.lerp(peak, 1, zhu.ease.smoothstep(settle));
    }
    const anchor = position(state, target.side, target.index);
    const pos = anchor.addY(-52 - rise * zhu.ease.cubeOut(t));
    const color = if (heal) Color.rgb(77, 255, 107) else Color.rgb(255, 46, 41);
    const option: zhu.text.Option = .{
        .anchor = .center,
        .color = color.scaleAlpha(alpha),
        .scale = zhu.text.sizeToScale(20).scale(scale),
        .shadow = .{ .color = .rgba(5, 5, 8, 199) },
    };
    const amount = @abs(target.hpChange);
    if (heal) {
        zhu.text.drawFmt("+{d}", .{amount}, pos, option);
    } else {
        zhu.text.drawFmt("{d}", .{amount}, pos, option);
    }
}

pub fn position(state: *const State, side: State.Side, index: usize) Vector2 {
    const count = state.unitCount(side);
    // 以队伍中点为原点，偶数人数时中心落在中间两人之间。
    // 两侧都从上往下排列，按索引绘制即可让下方角色遮住上方角色。
    const center = Vector2.xy(if (side == .party) 480 else 160, 172);
    const step: Vector2 = if (side == .party) .xy(18, 28) else .xy(-18, 30);
    const middle = @as(f32, @floatFromInt(count - 1)) * 0.5;
    const distance = @as(f32, @floatFromInt(index)) - middle;
    var pos = center.add(step.scale(distance));
    pos.y = std.math.clamp(pos.y, 96, 226);
    return pos;
}
