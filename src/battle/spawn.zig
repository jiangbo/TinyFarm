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

pub const Offset = struct { value: zhu.Vector2 = .zero };

pub const Move = struct {
    from: zhu.Vector2,
    to: zhu.Vector2,
    ease: zhu.Ease,

    pub fn offset(self: Move, timer: zhu.Timer) zhu.Vector2 {
        return self.from.mix(self.to, timer.ease(self.ease));
    }
};

pub const DamagePopup = struct { change: i32 };

pub fn damagePopup(world: *World, anchor: Position, change: i32, elapsed: f32) void {
    const heal = change > 0;
    const timer: zhu.Timer = .{
        .duration = if (heal) 0.75 else 0.85,
        .elapsed = elapsed,
    };
    if (!timer.isRunning()) return;

    const rise: f32 = if (heal) 28 else 36;
    const move: Move = .{
        .from = .xy(0, -52),
        .to = .xy(0, -52 - rise),
        .ease = .cubeOut,
    };
    const popup = DamagePopup{ .change = change };
    _ = world.spawn(.{ anchor, timer, move, Offset{}, popup });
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
