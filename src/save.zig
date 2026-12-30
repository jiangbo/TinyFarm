const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const resource = @import("resource.zig");

const Allocator = std.mem.Allocator;
const World = ecs.World;
const MapId = component.map.Id;
const actor = component.actor;

pub const Summary = struct { day: u32 = 0, timestamp: i64 = 0 };

pub const Slot = union(enum) { empty, valid: Summary };

pub const Player = struct {
    avatar: resource.Avatar,
    map: component.map.Id,
    position: zhu.Vector2,
    facing: component.actor.Facing,
};

const Tile = struct {
    index: u32,
    ground: ?component.farm.Ground,
    object: ?resource.Maps.Object,
};

const Map = struct {
    day: u32,
    tileCount: u32,
    tiles: []Tile,
    defeatedEncounters: []const u32,

    fn capture(gpa: Allocator, entry: *const resource.Maps.Entry) Map {
        var tiles: std.ArrayList(Tile) = .empty;
        for (entry.tiles, 0..) |tile, index| {
            if (tile.ground == null and tile.object == null) continue;
            tiles.append(gpa, .{
                .index = @intCast(index),
                .ground = tile.ground,
                .object = tile.object,
            }) catch zhu.oom();
        }
        return .{
            .day = entry.day,
            .tileCount = @intCast(entry.tiles.len),
            .tiles = tiles.toOwnedSlice(gpa) catch zhu.oom(),
            .defeatedEncounters = entry.defeatedEncounters.items,
        };
    }

    fn restore(self: *const Map, gpa: Allocator, entry: *resource.Maps.Entry) void {
        entry.day = self.day;
        entry.tiles = gpa.alloc(resource.Maps.Tile, self.tileCount) catch zhu.oom();
        @memset(entry.tiles, .{});
        for (self.tiles) |tile| {
            entry.tiles[tile.index] = .{ .ground = tile.ground, .object = tile.object };
        }
        const defeated = &entry.defeatedEncounters;
        defeated.appendSlice(gpa, self.defeatedEncounters) catch zhu.oom();
    }
};

const Save = struct {
    timestamp: i64,
    clock: resource.Clock,
    player: Player,
    inventory: resource.Inventory,
    party: resource.Party.Record,
    quest: resource.Quest,
    maps: std.EnumArray(MapId, Map),
    timeScale: f32,
};

const version = 0;
const slotsPath = "saves/slots.bin";

var slots: ?[10]Slot = null;
var cached: ?zhu.save.Loaded(Save) = null;

pub fn getSlots() *const [10]Slot {
    if (slots) |*loaded| return loaded;
    slots = readSlots() catch @splat(.empty);
    return &slots.?;
}

fn readSlots() ![10]Slot {
    var file = try zhu.save.open(slotsPath);
    defer file.deinit();
    if (file.version != version) return error.UnsupportedVersion;
    return file.read([10]Slot);
}

fn readSave(path: []const u8) !zhu.save.Loaded(Save) {
    var file = try zhu.save.open(path);
    errdefer file.deinit();
    if (file.version != version) return error.UnsupportedVersion;
    return .{ .value = try file.read(Save), .arena = file.arena };
}

pub fn load(slot: u8) !void {
    std.debug.assert(cached == null);
    var buffer: [32]u8 = undefined;
    const path = zhu.formatZ(&buffer, "saves/slot{d}.bin", .{slot});
    cached = readSave(path) catch |err| {
        std.log.err("load slot {} failed: {}", .{ slot, err });
        return err;
    };
    std.log.info("game loaded: {s}", .{path});
}

pub fn mapId() MapId {
    return cached.?.value.player.map;
}

pub fn write(world: *const World, slot: u8) bool {
    const gpa = world.allocator;
    var nextSlots = getSlots().*;
    const record = capture(world);
    defer for (record.maps.values) |map| gpa.free(map.tiles);

    var buffer: [32]u8 = undefined;
    const path = zhu.formatZ(&buffer, "saves/slot{d}.bin", .{slot});

    nextSlots[slot] = .{ .valid = .{
        .day = record.clock.day,
        .timestamp = record.timestamp,
    } };
    zhu.save.write(path, record, .{ .version = version }) catch |err| {
        std.log.err("write {s} failed: {}", .{ path, err });
        return false;
    };
    zhu.save.write(slotsPath, nextSlots, .{ .version = version }) catch |err| {
        std.log.err("write {s} failed: {}", .{ slotsPath, err });
        return false;
    };
    slots = nextSlots;
    std.log.info("game saved: {s}", .{path});
    return true;
}

pub fn deinit() void {
    if (cached) |*record| record.deinit();
}

fn capture(world: *const World) Save {
    const maps = world.getResourcePtr(resource.Maps);
    maps.capture(world);
    var saved: std.EnumArray(MapId, Map) = undefined;
    for (&maps.entries.values, &saved.values) |*entry, *map| {
        map.* = Map.capture(world.allocator, entry);
    }

    const player = world.current(actor.Player).?;
    const character = world.get(player, ?actor.Actor) orelse actor.Actor{};

    return .{
        .timestamp = zhu.timestamp().toSeconds(),
        .clock = world.getResource(resource.Clock),
        .player = .{
            .map = world.getResourcePtr(resource.Map).id,
            .position = world.get(player, component.Position),
            .facing = character.facing,
            .avatar = world.getResource(resource.Avatar),
        },
        .inventory = world.getResource(resource.Inventory),
        .party = world.getResourcePtr(resource.Party).record,
        .quest = world.getResource(resource.Quest),
        .maps = saved,
        .timeScale = world.getResource(resource.Settings).timeScale,
    };
}

/// 创建地图实体前恢复全局状态，保留缓存直到 takePlayer。
pub fn restoreGlobals(world: *World) void {
    const record = &cached.?.value;
    world.getResourcePtr(resource.Clock).* = record.clock;
    world.getResourcePtr(resource.Settings).timeScale = record.timeScale;
    world.getResourcePtr(resource.Inventory).* = record.inventory;
    world.getResourcePtr(resource.Party).restore(record.party);
    world.getResourcePtr(resource.Quest).* = record.quest;
    world.getResourcePtr(resource.Avatar).* = record.player.avatar;

    const gpa = world.allocator;
    const maps = world.getResourcePtr(resource.Maps);
    maps.reset(gpa);
    for (&record.maps.values, &maps.entries.values) |*map, *entry| {
        map.restore(gpa, entry);
    }
}

pub fn takePlayer() Player {
    const player = cached.?.value.player;
    cached.?.deinit();
    cached = null;
    return player;
}
