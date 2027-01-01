const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const World = ecs.World;
const Position = component.Position;

pub const Side = enum {
    enemy,
    party,

    pub fn opponent(self: Side) Side {
        return if (self == .party) .enemy else .party;
    }
};

pub const maxMonsters = blk: {
    var count: usize = 0;
    for (std.enums.values(config.Troop)) |troop| count = @max(count, troop.count());
    break :blk count;
};

// 站位在整场战斗中保持不变，倒下的单位也保留实体。
pub const Units = struct {
    party: [resource.Party.maxSlots]ecs.Entity,
    enemies: [maxMonsters]ecs.Entity,

    pub fn get(self: *const Units, side: Side, index: usize) ecs.Entity {
        return switch (side) {
            .party => self.party[index],
            .enemy => self.enemies[index],
        };
    }
};

// 仅用作 current 的键，记录菜单当前指向的参战实体。
pub const Targeted = struct {};

pub const HealthBar = struct {
    remaining: f32 = 0,
};

pub fn healthBar(world: *World, entity: ecs.Entity) ?*HealthBar {
    if (!resource.settings.battle.showEnemyHpBar) return null;
    if (!world.has(entity, config.Enemy.Id)) return null;
    return world.getOrAdd(entity, HealthBar{});
}

pub const Visual = struct {
    offset: zhu.Vector2 = .zero,
    alpha: f32 = 1,
    scale: f32 = 1,
};

pub const DamagePopup = struct {
    buffer: [12]u8,
    len: u8,
    color: zhu.Color,
};

const PopupMotion = struct {
    duration: f32,
    move: zhu.motion.Move,
    fade: zhu.motion.Fade,
    zoom: zhu.motion.Zoom,

    const damage = init(false);
    const heal = init(true);

    fn init(healing: bool) PopupMotion {
        const duration: f32 = if (healing) 0.75 else 0.85;
        const rise: f32 = if (healing) 28 else 36;
        const fadeStart: f32 = if (healing) 0.60 else 0.65;
        const peak: f32 = if (healing) 1.14 else 1.24;
        // 两种飘字都在 0.12 秒达到峰值。
        const peakAt = 0.12 / duration;
        return .{
            .duration = duration,
            .move = .{ .keys = &.{
                .{ .at = 0, .value = .xy(0, -52) },
                .{ .at = 1, .value = .xy(0, -52 - rise), .ease = .cubeOut },
            } },
            .fade = .{ .keys = &.{
                .{ .at = fadeStart, .value = 1 },
                .{ .at = 1, .value = 0, .ease = .smoothstep },
            } },
            .zoom = .{ .keys = &.{
                .{ .at = 0, .value = 0.78 },
                .{ .at = peakAt, .value = peak, .ease = .smoothstep },
                .{ .at = 1, .value = 1, .ease = .smoothstep },
            } },
        };
    }
};

pub fn damagePopup(world: *World, anchor: Position, change: i32, elapsed: f32) void {
    const heal = change > 0;
    const motion = if (heal) PopupMotion.heal else PopupMotion.damage;
    const timer: zhu.Timer = .{ .duration = motion.duration, .elapsed = elapsed };
    if (!timer.isRunning()) return;

    var popup: DamagePopup = undefined;
    const prefix = if (heal) "+" else "";
    const text = zhu.format(&popup.buffer, "{s}{d}", .{ prefix, @abs(change) });
    popup.len = @intCast(text.len);
    popup.color = if (heal) .rgb(77, 255, 107) else .rgb(255, 46, 41);
    _ = world.spawn(.{
        anchor,      timer,       popup,
        motion.move, motion.fade, motion.zoom,
        Visual{},
    });
}

pub fn enter(world: *World, sceneWorld: *const World, enemy: ecs.Entity) config.Troop {
    var units: Units = undefined;
    const party = sceneWorld.getResourcePtr(resource.Party);
    const members = party.activeMembers();
    for (members, 0..) |id, i| {
        units.party[i] = world.spawn(.{ id, position(.party, i, members.len) });
    }

    const troop = sceneWorld.get(enemy, component.map.Encounter).troop;
    const enemyId = troop.enemyId();
    const count = troop.count();
    for (0..count) |i| {
        units.enemies[i] = world.spawn(.{ enemyId, position(.enemy, i, count) });
    }
    world.addResource(units);
    return troop;
}

fn position(side: Side, index: usize, count: usize) Position {
    // 以队伍中点为原点，偶数人数时中心落在中间两人之间。
    // 两侧都从上往下排列，按索引绘制即可让下方角色遮住上方角色。
    const center = Position.xy(if (side == .party) 480 else 160, 172);
    const step: Position = if (side == .party) .xy(18, 28) else .xy(-18, 30);
    const middle = @as(f32, @floatFromInt(count - 1)) * 0.5;
    const distance = @as(f32, @floatFromInt(index)) - middle;
    var pos = center.add(step.scale(distance));
    pos.y = std.math.clamp(pos.y, 96, 226);
    return pos;
}
