const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const resource = @import("resource.zig");
const config = @import("config.zig");
const spawn = @import("spawn.zig");

const World = ecs.World;
const MapId = component.map.Id;
const spatial = zhu.extend.spatial;
const actor = component.actor;
const farm = component.farm;
const item = component.item;
const render = component.render;

pub const Summary = struct { day: u32 = 0, timestamp: i64 = 0 };

pub const Slot = union(enum) { empty, valid: Summary };

pub const Player = struct {
    avatar: resource.Avatar = .{},
    map: component.map.Id = .town,
    position: zhu.Vector2 = .zero,
    facing: component.actor.Facing = .down,
};

pub const Object = union(enum) {
    gone,
    crop: component.farm.Crop,
    chest: component.item.Chest,
    product: u8,
};

pub const Tile = struct {
    index: u32 = 0,
    ground: ?component.farm.Ground = null,
    object: ?Object = null,
};

pub const Map = struct {
    day: u32 = 0,
    tileCount: u32 = 0, // 写入存档时记录整图格数。
    tiles: []Tile = &.{},
    defeatedEncounters: std.ArrayList(u32) = .empty,
};

const MapRecord = struct {
    maps: std.EnumArray(MapId, Map) = .initFill(.{}),

    fn deinit(self: MapRecord, gpa: std.mem.Allocator) void {
        for (self.maps.values) |map| gpa.free(map.tiles);
    }
};

const Record = struct {
    timestamp: i64 = 0,
    clock: resource.Clock = .{},
    player: Player = .{},
    inventory: resource.Inventory = .{},
    party: resource.Party.Record = .{},
    quest: resource.Quest = .{},
    maps: MapRecord = .{},
    timeScale: f32 = 1,
};

const recordVersion = 0;
const slotsVersion = 0;
const slotsPath = "saves/slots.bin";

var slots: ?[10]Slot = null;
var cached: ?zhu.save.Loaded(Record) = null;
var states: std.EnumArray(MapId, Map) = .initFill(.{});

pub fn getSlots() *const [10]Slot {
    if (slots) |*loaded| return loaded;
    slots = readSlots() catch @splat(.empty);
    return &slots.?;
}

fn readSlots() ![10]Slot {
    var file = try zhu.save.open(slotsPath);
    defer file.deinit();
    if (file.version != slotsVersion) return error.UnsupportedVersion;
    return file.read([10]Slot);
}

fn readRecord(path: []const u8) !zhu.save.Loaded(Record) {
    var file = try zhu.save.open(path);
    errdefer file.deinit();
    if (file.version != recordVersion) return error.UnsupportedVersion;
    return .{ .value = try file.read(Record), .arena = file.arena };
}

pub fn readToCache(slot: u8) !void {
    std.debug.assert(cached == null);
    var buffer: [32]u8 = undefined;
    const path = zhu.formatZ(&buffer, "saves/slot{d}.bin", .{slot});
    cached = readRecord(path) catch |err| {
        std.log.err("load slot {} failed: {}", .{ slot, err });
        return err;
    };
    std.log.info("game loaded: {s}", .{path});
}

pub fn cachedMapId() MapId {
    return cached.?.value.player.map;
}

pub fn write(world: *const World, slot: u8) bool {
    const gpa = world.allocator;
    var nextSlots = getSlots().*;
    const record = capture(gpa, world);
    defer record.maps.deinit(gpa);

    var buffer: [32]u8 = undefined;
    const path = zhu.formatZ(&buffer, "saves/slot{d}.bin", .{slot});

    nextSlots[slot] = .{ .valid = .{
        .day = record.clock.day,
        .timestamp = record.timestamp,
    } };
    zhu.save.write(path, record, .{ .version = recordVersion }) catch |err| {
        std.log.err("write {s} failed: {}", .{ path, err });
        return false;
    };
    zhu.save.write(slotsPath, nextSlots, .{ .version = slotsVersion }) catch |err| {
        std.log.err("write {s} failed: {}", .{ slotsPath, err });
        return false;
    };
    slots = nextSlots;
    std.log.info("game saved: {s}", .{path});
    return true;
}

pub fn deinit(gpa: std.mem.Allocator) void {
    if (cached) |*record| record.deinit();
    cached = null;
    slots = null;
    resetMaps(gpa);
}

fn capture(gpa: std.mem.Allocator, world: *const World) Record {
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
        .maps = captureMaps(gpa, world),
        .timeScale = world.getResource(resource.Settings).timeScale,
    };
}

/// 创建地图实体前恢复全局状态，保留缓存直到 takePlayer。
pub fn restoreGlobals(gpa: std.mem.Allocator, world: *World) void {
    const record = &cached.?.value;
    world.getResourcePtr(resource.Clock).* = record.clock;
    world.getResourcePtr(resource.Settings).timeScale = record.timeScale;
    restoreMaps(gpa, record.maps);
    world.getResourcePtr(resource.Inventory).* = record.inventory;
    world.getResourcePtr(resource.Party).restore(record.party);
    world.getResourcePtr(resource.Quest).* = record.quest;
    world.getResourcePtr(resource.Avatar).* = record.player.avatar;
}

pub fn takePlayer() Player {
    const player = cached.?.value.player;
    cached.?.deinit();
    cached = null;
    return player;
}

pub fn resetMaps(gpa: std.mem.Allocator) void {
    for (&states.values) |*map| {
        gpa.free(map.tiles);
        map.defeatedEncounters.deinit(gpa);
    }
    states = .initFill(.{});
}

pub fn isDefeated(map: MapId, id: u32) bool {
    const defeated = states.getPtrConst(map).defeatedEncounters.items;
    return std.mem.findScalar(u32, defeated, id) != null;
}

pub fn recordVictory(world: *const World, encounter: component.map.Encounter) void {
    const map = world.getResourcePtr(resource.Map).id;
    const defeated = &states.getPtr(map).defeatedEncounters;
    if (encounter.respawnOnReload) {
        // 地图配置改为可重刷时，清除旧存档中的击败记录。
        if (std.mem.findScalar(u32, defeated.items, encounter.id)) |index| {
            _ = defeated.swapRemove(index);
        }
    } else {
        defeated.append(world.allocator, encounter.id) catch zhu.oom();
    }
}

pub fn captureMap(gpa: std.mem.Allocator, world: *const World) void {
    const current = world.getResourcePtr(resource.Map);
    const day = world.getResource(resource.Clock).day;
    const state = ensure(gpa, current.id, current.tiles.len, day);
    for (current.tiles, state.tiles) |tile, *saved| {
        saved.ground = tile.ground;
        if (objectAt(world, tile)) |object| {
            saved.object = object;
        } else if (tile.gone == .product) {
            saved.object = .gone;
        } else {
            saved.object = null;
        }
    }
    state.day = day;
}

pub fn applyMap(gpa: std.mem.Allocator, world: *World, current: *resource.Map) void {
    const day = world.getResource(resource.Clock).day;
    const state = ensure(gpa, current.id, current.tiles.len, day);
    advanceState(state, day);
    applyTiles(current, world, state.tiles);
}

fn captureMaps(gpa: std.mem.Allocator, world: *const World) MapRecord {
    captureMap(gpa, world);
    var result: MapRecord = .{};

    for (std.enums.values(MapId)) |id| {
        const state = states.getPtrConst(id);
        result.maps.set(id, .{
            .day = state.day,
            .tileCount = @intCast(state.tiles.len),
            .tiles = captureTiles(gpa, state),
            // 同步写档期间借用地图持有的列表，只有 tiles 是临时分配的。
            .defeatedEncounters = state.defeatedEncounters,
        });
    }

    return result;
}

fn restoreMaps(gpa: std.mem.Allocator, saved: MapRecord) void {
    resetMaps(gpa);
    for (std.enums.values(MapId)) |id| {
        const snapshot = saved.maps.get(id);
        if (snapshot.tileCount == 0) {
            std.debug.assert(snapshot.tiles.len == 0);
            continue;
        }
        const state = ensure(gpa, id, snapshot.tileCount, snapshot.day);
        const defeated = snapshot.defeatedEncounters;
        state.defeatedEncounters = defeated.clone(gpa) catch zhu.oom();
        for (snapshot.tiles) |tile| {
            std.debug.assert(tile.index < state.tiles.len);
            state.tiles[tile.index] = tile;
        }
    }
}

fn ensure(gpa: std.mem.Allocator, id: MapId, count: usize, day: u32) *Map {
    const entry = states.getPtr(id);
    if (entry.tiles.len != 0) {
        std.debug.assert(entry.tiles.len == count);
        return entry;
    }

    entry.tiles = gpa.alloc(Tile, count) catch zhu.oom();
    for (entry.tiles, 0..) |*tile, index| {
        tile.* = .{ .index = @intCast(index) };
    }
    entry.day = day;
    return entry;
}

fn captureTiles(gpa: std.mem.Allocator, state: *const Map) []Tile {
    var list: std.ArrayList(Tile) = .empty;

    if (state.tiles.len == 0) return &.{};

    for (state.tiles) |tile| {
        if (tile.ground == null and tile.object == null) continue;
        list.append(gpa, tile) catch zhu.oom();
    }

    return list.toOwnedSlice(gpa) catch zhu.oom();
}

fn advanceState(state: *Map, day: u32) void {
    if (day <= state.day) return;

    const days = day - state.day;
    for (0..days) |_| advanceStateOneDay(state);
    state.day = day;
}

fn advanceStateOneDay(state: *Map) void {
    for (state.tiles) |*tile| {
        const watered = tile.ground == .wet;
        // 浇水只影响当天，跨天后湿地统一变回干地。
        if (watered) tile.ground = .dry;

        if (tile.object) |*object| {
            if (object.* == .crop) _ = object.crop.advanceOneDay(watered);
        }
    }
}

fn applyTiles(current: *resource.Map, world: *World, tiles: []const Tile) void {
    for (tiles) |saved| {
        current.setGround(saved.index, saved.ground);
        const object = saved.object orelse continue;
        restoreObject(current, world, saved.index, object);
    }
}

fn objectAt(world: *const World, tile: resource.Map.Tile) ?Object {
    const object = tile.object orelse return null;
    return switch (object.kind) {
        .crop => .{ .crop = world.get(object.entity, farm.Crop) },
        .chest => .{ .chest = world.get(object.entity, item.Chest) },
        .product => .{ .product = world.get(object.entity, item.Product).health },
    };
}

fn restoreObject(map: *resource.Map, world: *World, index: usize, data: Object) void {
    switch (data) {
        .gone => {
            const entity = map.tiles[index].get(.product).?;
            const solid = world.get(entity, ?component.map.SolidRange);
            map.clearProduct(index, solid);
            world.destroyEntity(entity);
        },
        .crop => |crop| {
            const position = map.grid.indexToWorld(index);
            const entity = spawn.crop(world, position, crop);
            map.tiles[index].set(.crop, entity);
        },
        .chest => |saved| {
            const object = map.tiles[index].object.?;
            std.debug.assert(object.kind == .chest);
            const chest = world.getPtr(object.entity, item.Chest);
            chest.* = saved;
            if (!saved.opened) return;

            const entity = object.entity;
            const animator = world.getPtr(entity, zhu.SheetAnimator);
            const sprite = world.getPtr(entity, render.Sprite);
            // 已打开的宝箱固定显示最后一帧。
            sprite.image = animator.withFinished().image();
            world.remove(entity, zhu.SheetAnimator);
        },
        .product => |saved| {
            const object = map.tiles[index].object.?;
            std.debug.assert(object.kind == .product);
            world.getPtr(object.entity, item.Product).health = saved;
        },
    }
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
    var state = Map{
        .day = 1,
        .tiles = &tiles,
    };
    advanceState(&state, 2);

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
    var state = Map{
        .day = 1,
        .tiles = &tiles,
    };
    advanceState(&state, 3);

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

const testGrid: spatial.Grid = .{ .width = 10, .height = 12, .cellSide = 16 };

fn initTestMap() resource.Map {
    return resource.Map.init(std.testing.allocator, .school, testGrid);
}

test "当前地图和离线地图跨天推进规则一致" {
    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();
    world.addResource(initTestMap());
    const current = world.getResourcePtr(resource.Map);
    defer current.deinit(std.testing.allocator);

    const target = zhu.Vector2.xy(32, 48);
    const cropEntity = world.createEntity();
    world.add(cropEntity, farm.Crop{
        .kind = .strawberry,
        .stage = .seed,
        .next = 2,
    });
    world.add(cropEntity, render.Sprite{ .image = .{} });
    world.add(cropEntity, render.Render{ .layer = .crop });
    const tile = current.getTile(target).?;
    tile.ground = .wet;
    tile.set(.crop, cropEntity);
    world.addEvent(component.event.DayChanged{ .day = 2 });

    var tiles = [_]Tile{.{
        .ground = .wet,
        .object = .{ .crop = .{
            .kind = .strawberry,
            .stage = .seed,
            .next = 2,
        } },
    }};
    var state = Map{
        .day = 1,
        .tiles = &tiles,
    };
    @import("system/farm.zig").update(&world);
    advanceState(&state, 2);

    const currentCrop = world.get(cropEntity, farm.Crop);
    const offlineCrop = switch (state.tiles[0].object.?) {
        .crop => |crop| crop,
        else => unreachable,
    };
    try std.testing.expectEqual(offlineCrop.stage, currentCrop.stage);
    try std.testing.expectEqual(offlineCrop.next, currentCrop.next);
    try std.testing.expectEqual(state.tiles[0].ground, tile.ground);
}

test "恢复已打开宝箱会移除动画组件" {
    var current = initTestMap();
    defer current.deinit(std.testing.allocator);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const clip = [_]zhu.Animation.Frame{
        .{ .index = 0 },
        .{ .index = 1 },
    };
    const image = zhu.Image{ .size = .xy(32, 16) };

    const chest = world.createEntity();
    world.add(chest, item.Chest{});
    const sheet = zhu.Sheet.init(image, .xy(16, 16));
    const animation = zhu.SheetAnimator.init(sheet, &clip)
        .withLoop(false).withPaused(true);
    world.add(chest, animation);
    world.add(chest, render.Sprite{ .image = image });
    current.tiles[0].object = .{ .kind = .chest, .entity = chest };

    applyTiles(&current, &world, &.{.{ .object = .{ .chest = .{ .opened = true } } }});

    try std.testing.expect(world.get(chest, item.Chest).opened);
    try std.testing.expect(!world.has(chest, zhu.SheetAnimator));
    try std.testing.expectEqual(
        16,
        world.get(chest, render.Sprite).image.offset.x,
    );
}

test "恢复地图产出对象只写回生命" {
    var current = initTestMap();
    defer current.deinit(std.testing.allocator);

    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();

    const entity = world.createEntity();
    world.add(entity, item.Product{ .drop = .one(.stone), .health = 1 });
    current.tiles[0].object = .{ .kind = .product, .entity = entity };

    applyTiles(&current, &world, &.{.{ .object = .{ .product = 4 } }});

    const product = world.get(entity, item.Product);
    try std.testing.expectEqual(.stone, product.drop.item);
    try std.testing.expectEqual(1, product.drop.count);
    try std.testing.expectEqual(4, product.health);
}

test "恢复已移除的产出对象时只清除它自己的阻挡" {
    const gpa = std.testing.allocator;
    var world = ecs.World.init(gpa);
    defer world.deinit();

    var current = resource.Map.init(gpa, .school, testGrid);
    defer current.deinit(gpa);
    try current.areas.appendSlice(gpa, &.{
        .init(.xy(4, 0), .xy(4, 16)),
        .init(.xy(8, 0), .xy(4, 16)),
    });
    const areas = current.areas.items;
    current.collision.index = try spatial.StaticIndex.build(gpa, testGrid, areas);

    const entity = world.createEntity();
    world.add(entity, item.Product{ .drop = .one(.stone), .health = 1 });
    current.tiles[0].object = .{ .kind = .product, .entity = entity };
    world.add(entity, component.map.SolidRange{ .start = 0, .count = 1 });

    const productArea = zhu.Rect.init(.xy(5, 1), .one);
    const neighborArea = zhu.Rect.init(.xy(9, 1), .one);
    try std.testing.expect(current.collision.overlaps(productArea));
    try std.testing.expect(current.collision.overlaps(neighborArea));

    applyTiles(&current, &world, &.{.{ .object = .gone }});

    try std.testing.expectEqual(null, current.tiles[0].object);
    try std.testing.expectEqual(.product, current.tiles[0].gone);
    try std.testing.expect(!world.has(entity, item.Product));
    try std.testing.expect(!current.collision.overlaps(productArea));
    try std.testing.expect(current.collision.overlaps(neighborArea));
}
