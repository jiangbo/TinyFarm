const std = @import("std");
const zhu = @import("zhu");
const Settings = @import("../resource.zig").Settings;
const State = @import("State.zig");
const effect = @import("effect.zig");

const Vector2 = zhu.Vector2;
const Color = zhu.Color;
const pi = std.math.pi;

const Timing = struct {
    const windup = 0.08;
    const lunge = 0.14;

    motion: enum { attack, cast, item, escape },
    impact: f32,
    duration: f32,

    fn forAction(action: State.Action) Timing {
        const attack: Timing = .{
            .motion = .attack,
            .impact = windup + lunge,
            .duration = 0.72,
        };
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

const Popup = struct {
    anchor: Vector2,
    change: i32,
    elapsed: f32,

    fn duration(self: Popup) f32 {
        return if (self.change > 0) 0.75 else 0.85;
    }
};

// 3 倍速下最短的道具动作耗时 0.46 / 3 秒，飘字最多保留 0.85 秒。
var popups: [6]Popup = undefined;
var popupCount: usize = 0;
var settings: Settings.Battle = undefined;
var current: ?Timeline = null;
// 血条在动作结束后仍可继续显示，选中目标时保持不透明。
var barTime: [State.maxMonsters]f32 = @splat(0);
const fadeTime = 0.35;

pub fn enter(battle: Settings.Battle) void {
    settings = battle;
    popupCount = 0;
    current = null;
    barTime = @splat(0);
}

pub fn active() bool {
    return current != null;
}

pub fn nextTurn() ?State.NextTurn {
    const timeline = current orelse return null;
    return timeline.result.next;
}

pub fn begin(state: *const State, result: State.Result) void {
    const actor = state.order()[state.currentTurn];
    const timing = Timing.forAction(result.action);
    var forward = Vector2.xy(if (actor.side == .party) -14 else 14, 0);
    if (result.target) |target| {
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
    if (!settings.showEnemyHpBar) return;
    const time = &barTime[index];
    time.* = @max(0, time.* - delta);
    if (selected) time.* = @max(time.*, fadeTime);
}

// 只在动作结束的那一帧交回行动结果。
pub fn update(state: *const State, delta: f32) ?State.Result {
    var live: usize = 0;
    for (popups[0..popupCount]) |*popup| {
        popup.elapsed += delta;
        if (popup.elapsed >= popup.duration()) continue;
        popups[live] = popup.*;
        live += 1;
    }
    popupCount = live;

    const timeline = if (current) |*value| value else return null;
    const speed = settings.animationSpeed();
    const impact = timeline.timing.impact;
    const before = timeline.elapsed;
    timeline.elapsed += delta * speed;
    if (before < impact and timeline.elapsed >= impact) {
        // 命中后的粒子、飘字和血条都按实际时间播放。
        const elapsed = (timeline.elapsed - impact) / speed;
        onImpact(state, timeline.result, elapsed);
    }
    if (timeline.elapsed < timeline.timing.duration) return null;
    const result = timeline.result;
    current = null;
    return result;
}

fn onImpact(state: *const State, result: State.Result, elapsed: f32) void {
    const target = result.target orelse return;
    const anchor = position(state, target.side, target.index);
    effect.play(result, anchor, elapsed);
    if (target.hpChange == 0) return;
    if (settings.showEnemyHpBar and target.side == .enemy) {
        barTime[target.index] = 2 + fadeTime;
    }
    if (!settings.showDamagePopup) return;
    const popup: Popup = .{
        .anchor = anchor,
        .change = target.hpChange,
        .elapsed = elapsed,
    };
    if (elapsed >= popup.duration()) return;
    popups[popupCount] = popup;
    popupCount += 1;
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
    option: zhu.batch.Option = .{},

    fn move(self: *Pose, timeline: Timeline) void {
        const elapsed = timeline.elapsed;
        const forward = timeline.forward;
        const duration = timeline.timing.duration;
        switch (timeline.timing.motion) {
            .attack => {
                var seq = zhu.Sequence.init(elapsed);
                if (seq.step(Timing.windup)) |p| {
                    const prepare = p.ease(.smoothstep);
                    self.offset = forward.scale(prepare.scale(-0.2));
                    self.option.scale = .all(prepare.mix(1, 1.015));
                } else if (seq.step(Timing.lunge)) |p| {
                    const lunge = p.ease(.smoothstep);
                    const jump = lunge.pulse();
                    const distance = lunge.mix(-0.2, 1);
                    self.offset = forward.scale(distance).addY(jump.scale(-8));
                    self.option.scale = .all(jump.mix(1, 1.03));
                } else if (seq.step(0.20)) |p| {
                    self.offset = forward.scale(p.ease(.smoothstep).mix(1, 0));
                }
            },
            .cast => {
                const t = elapsed / duration;
                const step = @min(t / 0.30, (1 - t) / 0.24);
                const pulse = zhu.Progress.init(t).pulse();
                self.offset = forward.scale(zhu.applyEase(.smoothstep, step));
                self.offset.y += pulse.scale(-2);
                self.option.scale = .all(pulse.mix(1, 1.018));
                self.option = self.option.withFloatColor(1.08, 1.05, 1.18, 1);
            },
            .item => {
                const pulse = zhu.Progress.init(elapsed / duration).pulse();
                self.offset.y = pulse.scale(-4);
                self.option.scale = .all(pulse.mix(1, 1.035));
            },
            .escape => {
                const time = zhu.Progress.init(elapsed / duration);
                const pulse = time.pulse();
                if (timeline.result.next == .escaped) {
                    self.offset.x = time.scale(36);
                } else {
                    self.offset.x = pulse.scale(16);
                }
                self.option.scale = .all(pulse.mix(1, 1.035));
            },
        }
    }
};

pub fn pose(state: *const State, side: State.Side, index: usize) Pose {
    var result: Pose = .{};
    var fall = zhu.Progress.init(1);
    var flash = false;
    if (current) |timeline| {
        const actor = state.order()[state.currentTurn];
        if (actor.side == side and actor.index == index) {
            result.move(timeline);
        }
        if (timeline.targetFor(side, index)) |target| {
            const timing = timeline.timing;
            const t = (timeline.elapsed - timing.impact) / 0.30;
            const hit = target.hpChange < 0 or target.addedStatus != null;
            if (t >= 0 and t <= 1 and hit) {
                const direction: f32 = if (@sin(t * pi * 10) >= 0) 1 else -1;
                result.offset.x += direction * (1 - t) * 7;
                flash = true;
            }
            const start = @max(0.36, timing.impact);
            fall = zhu.Progress.range(start, timing.duration, timeline.elapsed)
                .ease(.smoothstep);
        }
    }
    if (hp(state, side, index) <= 0) {
        result.offset.y += fall.scale(10);
        result.option.radian = fall.scale(pi / 2.0);
        const base = if (flash) Color.rgb(151, 64, 73) else Color.rgb(115, 122, 140);
        result.option.color = base.scaleAlpha(0.65 * fall.mix(1, 0.38));
    } else if (flash) {
        result.option = result.option.withFloatColor(1.32, 0.52, 0.52, 1);
    }
    return result;
}

pub fn drawBar(state: *const State, index: usize, top: Vector2, selected: bool) void {
    if (!settings.showEnemyHpBar) return;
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
                const step = sinceHit / settings.animationSpeed() * 10;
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

pub fn drawPopups() void {
    for (popups[0..popupCount]) |popup| drawPopup(popup);
}

fn drawPopup(popup: Popup) void {
    const elapsed = popup.elapsed;
    const heal = popup.change > 0;
    const duration = popup.duration();
    const t = elapsed / duration;
    const rise: f32 = if (heal) 28 else 36;
    const fade: f32 = if (heal) 0.60 else 0.65;
    const alpha = zhu.Progress.range(fade, 1, t).ease(.smoothstep).mix(1, 0);
    const peak: f32 = if (heal) 1.14 else 1.24;
    const scale = zhu.sampleKeys(f32, &.{
        .{ .at = 0, .value = 0.78 },
        .{ .at = 0.12, .value = peak, .ease = .smoothstep },
        .{ .at = duration, .value = 1, .ease = .smoothstep },
    }, elapsed);
    const offset = zhu.Progress.init(t).ease(.cubeOut).scale(rise);
    const pos = popup.anchor.addY(-52 - offset);
    const color = if (heal) Color.rgb(77, 255, 107) else Color.rgb(255, 46, 41);
    const option: zhu.text.Option = .{
        .anchor = .center,
        .color = color.scaleAlpha(alpha),
        .scale = zhu.text.sizeToScale(20).scale(scale),
        .shadow = .{ .color = .rgba(5, 5, 8, 199) },
    };
    const amount = @abs(popup.change);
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
