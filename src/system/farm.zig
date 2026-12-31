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

fn addTestMap(world: *World, allocator: std.mem.Allocator) *resource.Map {
    world.addResource(resource.Map.init(allocator, .school, .{
        .width = 1,
        .height = 1,
        .cellSide = 16,
    }));
    const current = world.getResourcePtr(resource.Map);
    current.tiles[0].marks.insert(.arable);
    return current;
}

test "seedPlant 已有作物时不扣种子" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    var arena = std.heap.ArenaAllocator.init(world.allocator);
    defer arena.deinit();
    const current = addTestMap(&world, arena.allocator());

    world.addResource(resource.Inventory{});
    const inv = world.getResourcePtr(resource.Inventory);
    _ = inv.add(.strawberry_seed, 2);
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

test "同一帧先浇水，再结算跨天生长" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    var arena = std.heap.ArenaAllocator.init(world.allocator);
    defer arena.deinit();
    const current = addTestMap(&world, arena.allocator());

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

test "当前地图和离线地图跨天推进规则一致" {
    var world = ecs.World.init(std.testing.allocator);
    defer world.deinit();
    const render = component.render;
    var arena = std.heap.ArenaAllocator.init(world.allocator);
    defer arena.deinit();
    const current = addTestMap(&world, arena.allocator());

    const cropEntity = world.createEntity();
    const seed = Crop{
        .kind = .strawberry,
        .stage = .seed,
        .next = 2,
    };
    world.add(cropEntity, seed);
    world.add(cropEntity, render.Sprite{ .image = .{} });
    world.add(cropEntity, render.Render{ .layer = .crop });
    const tile = current.getTile(testTarget).?;
    tile.ground = .wet;
    tile.set(.crop, cropEntity);
    world.addEvent(event.DayChanged{ .day = 2 });

    var tiles = [_]resource.Maps.Tile{.{ .ground = .wet, .object = .{ .crop = seed } }};
    var state = resource.Maps.Entry{
        .day = 1,
        .tiles = &tiles,
    };
    update(&world);
    state.advance(2);

    const currentCrop = world.get(cropEntity, Crop);
    const offlineCrop = switch (state.tiles[0].object.?) {
        .crop => |crop| crop,
        else => unreachable,
    };
    try std.testing.expectEqual(offlineCrop.stage, currentCrop.stage);
    try std.testing.expectEqual(offlineCrop.next, currentCrop.next);
    try std.testing.expectEqual(state.tiles[0].ground, tile.ground);
}
