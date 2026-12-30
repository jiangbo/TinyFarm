const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const spawn = @import("../spawn.zig");
const resource = @import("../resource.zig");

const Player = component.actor.Player;
const UseFrame = component.actor.UseFrame;
const WantUse = component.actor.WantUse;
const Crop = component.farm.Crop;
const CropEnum = component.farm.CropEnum;
const ItemId = component.item.Id;
const Pickup = component.item.Pickup;
const Product = component.item.Product;
const event = component.event;
const World = ecs.World;

pub fn update(world: *World) void {
    updateTool(world);
    const days = world.getEvent(event.DayChanged);
    if (days.len == 0) return;

    const current = world.getResourcePtr(resource.Map);
    for (days) |_| {
        for (current.tiles, 0..) |*tile, index| {
            // 浇水只影响当天，跨天后湿地变干。
            const watered = tile.ground == .wet;
            if (watered) current.setGround(index, .dry);

            const entity = tile.get(.crop) orelse continue;
            const crop = world.getPtr(entity, Crop);
            if (crop.advanceOneDay(watered)) {
                const render = component.render;
                const sprite, const layer = spawn.cropSprite(crop.*);
                world.getPtr(entity, render.Sprite).* = sprite;
                world.getPtr(entity, render.Render).layer = layer;
            }
            crop.watered = false;
        }
    }
}

fn updateTool(world: *World) void {
    const player = world.current(Player) orelse return;
    if (!world.has(player, UseFrame)) return;

    useItem(world, world.get(player, WantUse));

    // 一次动作只结算一次，结算后清理关键帧标记和意图。
    world.remove(player, UseFrame);
    world.remove(player, WantUse);
}

fn useItem(world: *World, want: WantUse) void {
    const current = world.getResourcePtr(resource.Map);
    // WantUse.item 是点击瞬间锁定的物品，不读取当前快捷栏状态。
    switch (want.item) {
        .hoe => if (hoe(current, want.target)) {
            world.addEvent(event.SoundPlay{ .id = .hoe });
        },
        .water => water(world, current, want.target),
        .sickle => harvest(world, current, want.target),
        .strawberry_seed => useSeed(world, current, want, .strawberry),
        .potato_seed => useSeed(world, current, want, .potato),
        .pickaxe, .axe => hitProduct(world, current, want),
        else => unreachable,
    }
}

fn hoe(current: *resource.Map, position: zhu.Vector2) bool {
    const index = current.grid.worldToIndex(position) orelse return false;
    const tile = &current.tiles[index];
    if (tile.ground != null or tile.object != null) return false;
    const marks = tile.marks;
    if (!marks.contains(.arable)) return false;
    if (marks.contains(.water)) return false;
    if (marks.contains(.occupied)) return false;
    const body = current.grid.indexToRect(index);
    if (current.collision.overlaps(body)) return false;
    current.setGround(index, .dry);
    return true;
}

fn harvest(world: *World, current: *resource.Map, position: zhu.Vector2) void {
    const tile = current.getTile(position) orelse return;
    const entity = tile.get(.crop) orelse return;
    const crop = world.get(entity, Crop);
    if (crop.stage != .mature) return;

    // 成熟作物先从地块移除，再生成一个可拾取产物。
    const item = config.harvestItem(crop.kind);
    world.destroyEntity(entity);
    tile.object = null;
    spawn.pickup(world, .{
        .item = item,
        .origin = position.add(current.grid.halfCell()),
    });
    world.addEvent(event.SoundPlay{ .id = .harvest });
}

fn useSeed(world: *World, current: *resource.Map, want: WantUse, kind: CropEnum) void {
    const tile = current.getTile(want.target) orelse return;
    if (tile.ground == null or tile.object != null) return;

    const inv = world.getResourcePtr(resource.Inventory);
    if (!inv.use(want.item, 1)) return;

    const stage = config.cropStage(kind, .seed);
    const crop = spawn.crop(world, want.target, .{
        .kind = kind,
        .next = stage.duration,
    });
    tile.set(.crop, crop);
    world.addEvent(event.SoundPlay{ .id = .plant });
}

fn water(world: *World, current: *resource.Map, position: zhu.Vector2) void {
    const index = current.grid.worldToIndex(position) orelse return;
    const tile = &current.tiles[index];
    if (tile.ground == null) return;
    current.setGround(index, .wet);

    if (tile.get(.crop)) |entity| {
        world.getPtr(entity, Crop).watered = true;
    }
    world.addEvent(event.SoundPlay{ .id = .water });
}

fn hitProduct(world: *World, current: *resource.Map, want: WantUse) void {
    const hit = config.Item.get(want.item).hit.?;
    const index = current.grid.worldToIndex(want.target) orelse return;
    const entity = current.tiles[index].get(.product) orelse return;
    const product = world.getPtr(entity, Product);
    if (product.drop.item != hit.drop.item) return;

    std.debug.assert(product.health > 0);
    product.health -= 1;
    // reset 后动画系统会在下一次 update 立即处理第一帧。
    if (world.getPtr(entity, ?zhu.SheetAnimator)) |animator| animator.reset();

    world.addEvent(event.SoundPlay{ .id = toolSound(want.item) });
    if (product.health != 0) return;

    // drop.count 表示最大掉落数量，实际掉落 1 到 count 个，
    // 合并为一个带数量的掉落物，拾取时一次性获得全部。
    std.debug.assert(product.drop.count > 0);
    const dropCount = zhu.random.intMost(u32, 1, product.drop.count);
    const origin = want.target.add(current.grid.halfCell());
    spawn.pickup(world, .{
        .item = product.drop.item,
        .count = dropCount,
        .origin = origin,
    });
    const solid = world.get(entity, ?component.map.SolidRange);
    current.clearProduct(index, solid);
    world.destroyEntity(entity);
}

fn toolSound(tool: ItemId) component.sound.Id {
    return switch (tool) {
        .axe => .axe,
        .pickaxe => .pickaxe,
        else => unreachable,
    };
}

const testTarget = zhu.Vector2.zero;

fn addTestMap(world: *World) *resource.Map {
    world.addResource(resource.Map.init(std.testing.allocator, .school, .{
        .width = 1,
        .height = 1,
        .cellSide = 16,
    }));
    const current = world.getResourcePtr(resource.Map);
    current.tiles[0].marks.insert(.arable);
    return current;
}

fn testInventory(world: *World) *resource.Inventory {
    if (world.getResourcePtr(?resource.Inventory)) |inv| return inv;
    world.addResource(resource.Inventory{});
    return world.getResourcePtr(resource.Inventory);
}

fn setActiveItem(world: *World, item: ItemId, count: u32) void {
    const inv = testInventory(world);
    inv.reset();
    _ = inv.add(item, count);
}

fn addTestProduct(world: *World, product: Product) ecs.Entity {
    const entity = world.createEntity();
    world.add(entity, product);
    world.getResourcePtr(resource.Map).getTile(testTarget).?.set(.product, entity);
    return entity;
}

test "锄地要求可耕作且没有地图阻挡语义" {
    const gpa = std.testing.allocator;
    const grid: zhu.extend.spatial.Grid = .{ .width = 1, .height = 1, .cellSide = 16 };
    var tiles = [_]resource.Map.Tile{.{}};
    const tile = &tiles[0];
    var current: resource.Map = .{ .id = .school, .grid = grid, .tiles = &tiles };
    current.collision.mask = try .init(gpa, grid);
    defer current.collision.deinit(gpa);

    const position = zhu.Vector2.xy(8, 8);
    try std.testing.expect(!hoe(&current, position));

    tile.marks.insert(.arable);
    try std.testing.expect(hoe(&current, position));
    try std.testing.expectEqual(.dry, tile.ground);
    try std.testing.expect(!hoe(&current, position));
    tile.ground = null;

    tile.set(.crop, 0);
    try std.testing.expect(!hoe(&current, position));
    tile.object = null;

    tile.marks.insert(.water);
    try std.testing.expect(!hoe(&current, position));
    tile.marks.remove(.water);

    tile.marks.insert(.occupied);
    try std.testing.expect(!hoe(&current, position));
    tile.marks.remove(.occupied);

    current.collision.setCellsInRect(grid.indexToRect(0));
    try std.testing.expect(!hoe(&current, position));
}

test "锄地在工具动作的生效帧结算" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{ .item = .hoe, .target = testTarget });
    update(&world);
    try std.testing.expectEqual(null, current.getTile(testTarget).?.ground);

    world.add(player, UseFrame{});
    update(&world);
    try std.testing.expectEqual(.dry, current.getTile(testTarget).?.ground);
}

test "seedPlant 会种植并扣种子" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const inv = testInventory(&world);
    setActiveItem(&world, .strawberry_seed, 2);
    current.getTile(testTarget).?.ground = .dry;

    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{
        .item = .strawberry_seed,
        .target = testTarget,
    });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(1, inv.bag.count(.strawberry_seed));

    const cropEntity = current.getTile(testTarget).?.get(.crop).?;
    const crop = world.get(cropEntity, Crop);
    try std.testing.expectEqual(.strawberry, crop.kind);
    try std.testing.expectEqual(.seed, crop.stage);
}

test "seedPlant 没有种子时不会种植" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    _ = testInventory(&world);
    current.getTile(testTarget).?.ground = .dry;

    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{
        .item = .strawberry_seed,
        .target = testTarget,
    });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(null, current.getTile(testTarget).?.get(.crop));
}

test "seedPlant 无耕地时不扣种子" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const inv = testInventory(&world);
    setActiveItem(&world, .strawberry_seed, 2);

    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{
        .item = .strawberry_seed,
        .target = testTarget,
    });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(2, inv.bag.count(.strawberry_seed));
    try std.testing.expectEqual(null, current.getTile(testTarget).?.get(.crop));
}

test "seedPlant 已有作物时不扣种子" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const inv = testInventory(&world);
    setActiveItem(&world, .strawberry_seed, 2);
    current.getTile(testTarget).?.ground = .dry;
    const oldCrop = world.createEntity();
    world.add(oldCrop, Crop{ .kind = .potato });
    current.getTile(testTarget).?.set(.crop, oldCrop);

    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{
        .item = .strawberry_seed,
        .target = testTarget,
    });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(2, inv.bag.count(.strawberry_seed));
    try std.testing.expectEqual(oldCrop, current.getTile(testTarget).?.get(.crop).?);
}

test "浇水只作用于耕地" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const tile = current.getTile(testTarget).?;
    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{ .item = .water, .target = testTarget });
    world.add(player, UseFrame{});
    update(&world);
    try std.testing.expectEqual(null, tile.ground);

    tile.ground = .dry;
    world.add(player, WantUse{ .item = .water, .target = testTarget });
    world.add(player, UseFrame{});
    update(&world);

    try std.testing.expectEqual(.wet, tile.ground);
}

test "同一帧先浇水，再结算跨天生长" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const crop = world.createEntity();
    world.add(crop, Crop{
        .kind = .strawberry,
        .stage = .seed,
        .next = 4,
    });
    const tile = current.getTile(testTarget).?;
    tile.ground = .dry;
    tile.set(.crop, crop);
    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{ .item = .water, .target = testTarget });
    world.add(player, UseFrame{});
    world.addEvent(event.DayChanged{ .day = 2 });

    update(&world);

    const result = world.get(crop, Crop);
    try std.testing.expectEqual(@as(f32, 2), result.next);
    try std.testing.expectEqual(component.farm.Ground.dry, tile.ground);
}

test "斧头命中木材产出对象会减少生命" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const entity = addTestProduct(&world, .{ .drop = .one(.timber), .health = 2 });
    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{ .item = .axe, .target = testTarget });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(entity, current.getTile(testTarget).?.get(.product).?);
    try std.testing.expectEqual(1, world.get(entity, Product).health);
    try std.testing.expectEqual(0, world.count(Pickup));
}

test "错误工具不会命中产出对象" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const entity = addTestProduct(&world, .{ .drop = .one(.stone), .health = 2 });
    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{ .item = .axe, .target = testTarget });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(entity, current.getTile(testTarget).?.get(.product).?);
    try std.testing.expectEqual(2, world.get(entity, Product).health);
    try std.testing.expectEqual(0, world.count(Pickup));
}

test "镐子击碎石头会生成掉落" {
    zhu.random.init(1);
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const entity = addTestProduct(&world, .{
        .drop = .{ .item = .stone, .count = 2 },
        .health = 1,
    });
    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{ .item = .pickaxe, .target = testTarget });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(null, current.getTile(testTarget).?.get(.product));
    try std.testing.expect(!world.has(entity, Product));

    _, const pickups = world.slice(Pickup);
    try std.testing.expectEqual(1, pickups.len);
    try std.testing.expectEqual(ItemId.stone, pickups[0].item);
    try std.testing.expect(pickups[0].count >= 1);
    try std.testing.expect(pickups[0].count <= 2);
}

test "sickle 会收获成熟作物并生成掉落物" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    current.getTile(testTarget).?.ground = .dry;
    const crop = world.createEntity();
    world.add(crop, Crop{ .stage = .mature, .kind = .potato });
    current.getTile(testTarget).?.set(.crop, crop);

    const player = world.createCurrentEntity(Player);
    world.add(player, WantUse{ .item = .sickle, .target = testTarget });
    world.add(player, UseFrame{});

    update(&world);

    try std.testing.expectEqual(null, current.getTile(testTarget).?.get(.crop));
    try std.testing.expectEqual(null, world.get(crop, ?Crop));

    _, const pickups = world.slice(Pickup);
    try std.testing.expectEqual(1, pickups.len);
    try std.testing.expectEqual(ItemId.potato, pickups[0].item);
}

test "当前地图和离线地图跨天推进规则一致" {
    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();
    const farm = component.farm;
    const render = component.render;
    const current = addTestMap(&world);
    defer current.deinit(std.testing.allocator);

    const target = testTarget;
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

    var tiles = [_]resource.Maps.Tile{.{
        .ground = .wet,
        .object = .{ .crop = .{
            .kind = .strawberry,
            .stage = .seed,
            .next = 2,
        } },
    }};
    var state = resource.Maps.Entry{
        .day = 1,
        .tiles = &tiles,
    };
    update(&world);
    state.advance(2);

    const currentCrop = world.get(cropEntity, farm.Crop);
    const offlineCrop = switch (state.tiles[0].object.?) {
        .crop => |crop| crop,
        else => unreachable,
    };
    try std.testing.expectEqual(offlineCrop.stage, currentCrop.stage);
    try std.testing.expectEqual(offlineCrop.next, currentCrop.next);
    try std.testing.expectEqual(state.tiles[0].ground, tile.ground);
}
