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

pub const DamagePopup = struct {
    anchor: zhu.Vector2,
    change: i32,
    elapsed: f32,

    pub fn duration(self: DamagePopup) f32 {
        return if (self.change > 0) 0.75 else 0.85;
    }
};

pub fn enter(world: *World, sceneWorld: *const World, enemy: ecs.Entity) config.Troop {
    const party = sceneWorld.getResourcePtr(resource.Party);
    const members = party.activeMembers();
    for (members, 0..) |id, i| {
        _ = world.spawn(.{ id, position(.party, i, members.len) });
    }

    const troop = sceneWorld.get(enemy, component.map.Encounter).troop;
    const enemyId = troop.enemyId();
    const count = troop.count();
    for (0..count) |i| {
        _ = world.spawn(.{ enemyId, position(.enemy, i, count) });
    }
    return troop;
}

pub fn position(side: Side, index: usize, count: usize) Position {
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
