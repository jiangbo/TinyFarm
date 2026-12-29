const std = @import("std");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const World = ecs.World;
const Troop = config.Troop;
const Party = resource.Party;
const ActorId = Party.ActorId;
const Avatar = resource.Avatar;
const Inventory = resource.Inventory;
const Self = @This();
pub const Side = enum { enemy, party };

const Turn = struct {
    side: Side,
    index: usize,
    agi: i32,

    fn faster(_: void, a: Turn, b: Turn) bool {
        return a.agi > b.agi;
    }
};

const maxMonsters = blk: {
    var count: usize = 0;
    for (std.enums.values(Troop)) |troop| count = @max(count, troop.count());
    break :blk count;
};

enemyTroop: Troop,
monsterHp: [maxMonsters]i32 = undefined,
avatar: Avatar,
party: *Party,
inventory: *const Inventory,
turnOrder: [Party.maxSlots + maxMonsters]Turn = undefined,
currentTurn: usize = 0,

pub fn init(world: *const World, troop: Troop) Self {
    const party = world.getResource(Party);
    const active = party.activeMembers();
    var self: Self = .{
        .enemyTroop = troop,
        .avatar = world.getResource(Avatar).*,
        .party = party,
        .inventory = world.getResource(Inventory),
    };
    for (active, 0..) |id, i| {
        const stats = party.status.get(id).stats;
        self.turnOrder[i] = .{
            .side = .party,
            .index = i,
            .agi = stats.agi,
        };
    }

    // 先填入队员再填入敌人，稳定排序使同敏捷单位保持入场顺序。
    const enemyStats = troop.enemy().stats;
    for (0..troop.count()) |i| {
        self.monsterHp[i] = enemyStats.mhp;
        self.turnOrder[active.len + i] = .{
            .side = .enemy,
            .index = i,
            .agi = @max(1, enemyStats.agi),
        };
    }
    const order = self.turnOrder[0 .. active.len + troop.count()];
    std.mem.sort(Turn, order, {}, Turn.faster);
    for (order) |turn| {
        if (turn.side == .enemy or party.member(active[turn.index]).hp > 0) break;
        self.currentTurn += 1;
    }
    return self;
}

pub fn actingMemberId(self: *const Self) ?ActorId {
    const turn = self.turnOrder[self.currentTurn];
    if (turn.side == .enemy) return null;
    return self.party.activeMembers()[turn.index];
}
