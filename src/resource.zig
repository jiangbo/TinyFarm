const std = @import("std");
const ecs = @import("ecs");

const config = @import("config.zig");

pub const Avatar = @import("resource/Avatar.zig");
pub const Clock = @import("resource/Clock.zig");
pub const Inventory = @import("resource/Inventory.zig");
pub const Map = @import("resource/Map.zig");
pub const MapAllocator = std.mem.Allocator;
pub const Maps = @import("resource/Maps.zig");
pub const Notice = @import("resource/Notice.zig");
pub const Party = @import("resource/Party.zig");
pub const Quest = @import("resource/Quest.zig");
pub const Settings = @import("resource/Settings.zig");

pub var settings: Settings = .{};

/// 随身灯的手动开关，实际亮灭由灯光系统决定。
pub const PlayerLight = struct {
    on: bool = false,
};

const World = ecs.World;
const ActorId = Party.ActorId;
const Part = config.Equipment.Part;

/// 成功时返回装备是否发生变化。
pub const EquipResult = error{BagFull}!bool;

pub fn equip(world: *World, id: ActorId, part: Part, index: usize) EquipResult {
    const party = world.getResourcePtr(Party);
    const bag = &world.getResourcePtr(Inventory).bag;
    const item = bag.get(index).?.item;

    if (party.member(id).equipment.get(part)) |old| {
        if (old == item) return false;
        if (!bag.useAt(index, .one(old))) return error.BagFull;
    } else {
        const removed = bag.subAt(index, 1);
        std.debug.assert(removed);
    }
    party.setEquipment(id, part, item);
    return true;
}

pub fn unequip(world: *World, id: ActorId, part: Part) EquipResult {
    const party = world.getResourcePtr(Party);
    const old = party.member(id).equipment.get(part) orelse return false;
    const inventory = world.getResourcePtr(Inventory);
    if (!inventory.bag.addAll(old, 1)) return error.BagFull;
    party.setEquipment(id, part, null);
    return true;
}
