const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const Map = @import("Map.zig");
const Clock = @import("Clock.zig");

const Maps = @This();
const Allocator = std.mem.Allocator;
const Id = component.map.Id;
const Encounter = component.map.Encounter;
const farm = component.farm;
const item = component.item;

pub const Object = union(enum) {
    gone,
    crop: component.farm.Crop,
    chest: component.item.Chest,
    product: u8,
};

pub const Tile = struct {
    ground: ?farm.Ground = null,
    object: ?Object = null,
};

pub const Entry = struct {
    day: u32 = 0,
    tiles: []Tile = &.{},
    defeatedEncounters: std.ArrayList(u32) = .empty,

    pub fn isDefeated(self: *const Entry, id: u32) bool {
        return std.mem.findScalar(u32, self.defeatedEncounters.items, id) != null;
    }

    pub fn recordVictory(self: *Entry, gpa: Allocator, encounter: Encounter) void {
        if (encounter.respawnOnReload) return;
        std.debug.assert(!self.isDefeated(encounter.id));
        self.defeatedEncounters.append(gpa, encounter.id) catch zhu.oom();
    }

    pub fn advance(self: *Entry, day: u32) void {
        while (self.day < day) : (self.day += 1) {
            for (self.tiles) |*tile| {
                const watered = tile.ground == .wet;
                if (watered) tile.ground = .dry;
                if (tile.object) |*object| {
                    if (object.* == .crop) _ = object.crop.advanceOneDay(watered);
                }
            }
        }
    }
};

entries: std.EnumArray(Id, Entry) = .initFill(.{}),

pub fn deinit(self: *Maps, gpa: Allocator) void {
    for (&self.entries.values) |*entry| {
        gpa.free(entry.tiles);
        entry.defeatedEncounters.deinit(gpa);
    }
}

pub fn reset(self: *Maps, gpa: Allocator) void {
    self.deinit(gpa);
    self.* = .{};
}

pub fn get(self: *Maps, id: Id) *Entry {
    return self.entries.getPtr(id);
}

pub fn capture(self: *Maps, world: *const ecs.World) void {
    const current = world.getResourcePtr(Map);
    const entry = self.get(current.id);
    if (entry.tiles.len == 0) {
        entry.tiles = world.allocator.alloc(Tile, current.tiles.len) catch zhu.oom();
    }
    for (current.tiles, entry.tiles) |tile, *saved| {
        saved.* = .{ .ground = tile.ground, .object = objectAt(world, tile) };
    }
    entry.day = world.getResource(Clock).day;
}

fn objectAt(world: *const ecs.World, tile: Map.Tile) ?Object {
    const object = tile.object orelse {
        return if (tile.gone == .product) .gone else null;
    };
    return switch (object.kind) {
        .crop => .{ .crop = world.get(object.entity, farm.Crop) },
        .chest => .{ .chest = world.get(object.entity, item.Chest) },
        .product => .{ .product = world.get(object.entity, item.Product).health },
    };
}

test "地图状态作物会按离线天数推进" {
    var tiles = [_]Tile{.{
        .ground = .wet,
        .object = .{ .crop = .{
            .kind = .strawberry,
            .stage = .seed,
            .next = 2,
        } },
    }};
    var state = Entry{
        .day = 1,
        .tiles = &tiles,
    };
    state.advance(2);

    const crop = switch (state.tiles[0].object.?) {
        .crop => |crop| crop,
        else => unreachable,
    };
    const sproutDuration = config.cropStage(.strawberry, .sprout).duration;
    try std.testing.expectEqual(farm.GrowthEnum.sprout, crop.stage);
    try std.testing.expectEqual(sproutDuration, crop.next);
    try std.testing.expectEqual(farm.Ground.dry, state.tiles[0].ground);
    try std.testing.expectEqual(@as(u32, 2), state.day);
}

test "湿地离线跨天只加速一天" {
    var tiles = [_]Tile{.{
        .ground = .wet,
        .object = .{ .crop = .{
            .kind = .strawberry,
            .stage = .seed,
            .next = 4,
        } },
    }};
    var state = Entry{
        .day = 1,
        .tiles = &tiles,
    };
    state.advance(3);

    const crop = switch (state.tiles[0].object.?) {
        .crop => |crop| crop,
        else => unreachable,
    };
    try std.testing.expectEqual(farm.GrowthEnum.seed, crop.stage);
    try std.testing.expectEqual(@as(f32, 1), crop.next);
    try std.testing.expectEqual(
        component.farm.Ground.dry,
        state.tiles[0].ground,
    );
}
