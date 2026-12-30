const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const config = @import("config.zig");
const spawn = @import("spawn.zig");
const resource = @import("resource.zig");

const tiled = zhu.extend.tiled;
const spatial = zhu.extend.spatial;
const Allocator = std.mem.Allocator;
const World = ecs.World;
const Entity = ecs.Entity;
const Map = resource.Map;
const Maps = resource.Maps;
const Position = component.Position;
const actor = component.actor;
const item = component.item;
const light = component.light;
const render = component.render;
const motion = component.motion;
const Id = component.map.Id;
const Marker = component.map.Marker;
const Trigger = component.map.Trigger;
const SolidRange = component.map.SolidRange;
const OpenPopup = component.event.OpenPopup;
const StartOffset = enum { none, left, right, top, bottom };

var cache: std.EnumMap(Id, ?tiled.Map) = .empty;
var arena: std.heap.ArenaAllocator = undefined;
var tileSets: ?[]const tiled.TileSet = null;

pub fn init(gpa: Allocator) void {
    arena = .init(gpa);
}

pub fn deinit(world: *World) void {
    unload(world);
    arena.deinit();
    cache = .empty;
    tileSets = null;
}

/// 预取地图，已请求过的地图直接复用缓存。
pub fn fetch(mapId: Id) void {
    if (cache.contains(mapId)) return;

    if (cache.count() == 0) {
        zhu.assets.loadFile(zhu.path(.tileSet), 0, struct {
            fn callback(_: u64, bytes: []const u8) void {
                const gpa = arena.allocator();
                tileSets = tiled.decodeTileSets(bytes, gpa) catch |err|
                    zhu.panic("failed to decode tilesets: {}", .{err});
            }
        }.callback);
    }
    cache.put(mapId, null);
    const name: zhu.FileName = switch (mapId) {
        inline else => |tag| @field(zhu.FileName, @tagName(tag)),
    };
    zhu.assets.loadFile(zhu.path(name), @backingInt(mapId), struct {
        fn callback(handle: u64, bytes: []const u8) void {
            const id: Id = @fromBackingInt(@intCast(handle));
            const gpa = arena.allocator();
            const map = tiled.decodeMap(bytes, gpa) catch |err|
                zhu.panic("failed to decode map {s}: {}", .{ @tagName(id), err });
            cache.put(id, map);
        }
    }.callback);
}

pub fn unload(world: *World) void {
    const map = world.getResourcePtr(?Map) orelse return;
    map.deinit(world.allocator);
    world.removeResource(Map);
    world.resetKeepResources();
}

const Context = struct {
    gpa: Allocator,
    world: *World,
    source: *const tiled.Map,
    loaded: *Map,
};

/// 预取完成后创建实体并返回地图资源，等待期间返回 null。
pub fn load(world: *World, id: Id) ?Map {
    std.debug.assert(world.getResourcePtr(?Map) == null);
    var map = cache.getAssertContains(id) orelse return null;
    map.tileSets = tileSets orelse return null;

    const gpa = world.allocator;
    const grid = map.grid;
    var loaded = Map.init(gpa, id, grid);
    loaded.props.backgroundColor = map.backgroundColor;
    loaded.bindSoil(map.tileSets);
    loaded.props.outdoor = switch (id) {
        .town, .home_exterior => true,
        .school, .home_interior => false,
    };
    if (!loaded.props.outdoor) {
        if (map.getClass("ambient")) |ambient| {
            loaded.props.ambient = .fromFloat(.{
                .r = ambient.get("red", f32) orelse 1,
                .g = ambient.get("green", f32) orelse 1,
                .b = ambient.get("blue", f32) orelse 1,
                .a = 1,
            });
        }
    }
    loaded.collision.mask = spatial.SolidMask.init(gpa, .{
        .width = grid.width * 2,
        .height = grid.height * 2,
        .cellSide = @divExact(grid.cellSide, 2),
    }) catch zhu.oom();

    const ctx = Context{
        .gpa = gpa,
        .world = world,
        .source = &map,
        .loaded = &loaded,
    };
    parseLayers(&ctx);
    loadQuestTargets(world, id);
    // 建表后不再追加矩形，销毁物件只需将对应矩形置空。
    const index = spatial.StaticIndex.build(gpa, grid, loaded.areas.items);
    loaded.collision.index = index catch zhu.oom();
    loaded.collision.bounds = .init(.zero, grid.size());

    // 原始地图没有住宅室外与城镇的连接，由游戏补充。
    const trigger: ?Trigger = switch (id) {
        .home_exterior => linkTrigger(.init(.xy(552, 227), .xy(7, 25)), .town, .left),
        .town => linkTrigger(.init(.xy(1, 227), .xy(7, 25)), .home_exterior, .right),
        else => null,
    };
    if (trigger) |value| world.add(world.createEntity(), value);

    const entry = world.getResourcePtr(Maps).get(id);
    if (entry.tiles.len != 0) {
        std.debug.assert(entry.tiles.len == loaded.tiles.len);
        entry.advance(world.getResource(resource.Clock).day);
        applyTiles(&ctx, entry.tiles);
    }
    return loaded;
}

fn applyTiles(ctx: *const Context, tiles: []const Maps.Tile) void {
    for (tiles, 0..) |saved, index| {
        ctx.loaded.setGround(index, saved.ground);
        const object = saved.object orelse continue;
        restoreObject(ctx, index, object);
    }
}

fn restoreObject(ctx: *const Context, index: usize, data: Maps.Object) void {
    const map = ctx.loaded;
    const world = ctx.world;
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

fn loadQuestTargets(world: *World, map: Id) void {
    for (std.enums.values(config.Quest.Id)) |id| {
        const target = config.Quest.get(id).objective.defeat;
        if (target.map != map) continue;
        world.add(world.createEntity(), Marker{
            .kind = .objective,
            .position = target.position,
            .title = target.marker,
            .category = .@"map.quest.objective",
            .description = .{ .progress = id },
        });
    }
}

fn parseLayers(ctx: *const Context) void {
    var foundFrontLayer = false;
    for (ctx.source.layers) |*layer| switch (layer.type) {
        .tile => parseTileLayer(ctx, layer),
        .image => parseImageLayer(ctx, layer),
        .object => {
            if (!foundFrontLayer and layer.isNamed("main")) {
                const start = ctx.loaded.vertexes.items.len;
                ctx.loaded.frontStart = start;
                foundFrontLayer = true;
            }
            parseObjectLayer(ctx, layer);
        },
    };

    if (!foundFrontLayer) {
        ctx.loaded.frontStart = ctx.loaded.vertexes.items.len;
    }

    std.log.info("map loaded: {}x{}, tiles: {}", .{
        ctx.loaded.grid.width,
        ctx.loaded.grid.height,
        ctx.loaded.vertexes.items.len,
    });
}

fn parseTileLayer(ctx: *const Context, layer: *const tiled.Layer) void {
    const map = ctx.source;
    const grid = ctx.loaded.grid;
    const solidLayer = layer.isNamed("solid");
    const rockLayer = layer.isNamed("rock");
    for (layer.data, 0..) |globalId, index| {
        if (globalId == 0) continue; // 0 表示空瓦片，跳过

        std.debug.assert(globalId & 0xF0000000 == 0);
        if (rockLayer) {
            loadRockTile(ctx, globalId, index);
            continue;
        }
        const position = grid.indexToWorld(index);
        if (solidLayer) {
            ctx.loaded.collision.setCellsInRect(grid.indexToRect(index));
            if (!layer.visible) continue;
            const image = map.getImage(globalId) orelse continue;
            if (!image.size.equal(grid.cellSize())) continue;
            const vertex = zhu.Vertex.fromImage(position, image);
            ctx.loaded.solidVertexes.append(ctx.gpa, vertex) catch zhu.oom();
            continue;
        }
        if (map.getSheetAnimator(globalId)) |animator| {
            ctx.loaded.animatedTiles.append(ctx.gpa, .{
                .vertex = ctx.loaded.vertexes.items.len,
                .animator = animator,
            }) catch zhu.oom();
            addImage(ctx, position, animator.image());
        } else if (map.getImage(globalId)) |image| {
            addImage(ctx, position, image);
        }

        const tile = map.getTile(globalId) orelse continue;
        if (tile.getProperty("tile_flag", []const u8)) |flag| {
            loadFlags(ctx, index, flag);
        }
    }
}

fn loadRockTile(ctx: *const Context, gid: u32, index: usize) void {
    const rect = ctx.loaded.grid.indexToRect(index);
    const entity = createProp(ctx.world);
    const fallback = zhu.Image{ .size = rect.size };
    const image = propImage(ctx, entity, gid, true) orelse fallback;
    // 瓦片层没有对象碰撞框，用瓦片底边排序。
    const position = rect.min.addY(rect.size.y);
    ctx.world.add(entity, position);
    ctx.world.add(entity, render.Sprite{
        .image = image,
        .offset = rect.min.sub(position),
        .size = rect.size,
    });

    const tile = ctx.source.getTile(gid) orelse return;
    const animation = tile.getProperty("anim_id", []const u8);
    const product = tileProduct(animation) orelse return;
    ctx.world.add(entity, product);

    const start = ctx.loaded.areas.items.len;
    addSolidRect(ctx, rect);
    ctx.world.add(entity, SolidRange{ .start = start, .count = 1 });
    ctx.loaded.tiles[index].set(.product, entity);
}

const TileFlag = enum {
    SOLID,
    BLOCK_N,
    BLOCK_S,
    BLOCK_W,
    BLOCK_E,
    HAZARD,
    WATER,
    INTERACT,
    ARABLE,
    OCCUPIED,
};

fn loadFlags(ctx: *const Context, index: usize, names: []const u8) void {
    const tile = ctx.loaded.grid.indexToRect(index);
    const half = tile.size.x * 0.5;
    var iter = std.mem.tokenizeScalar(u8, names, ',');
    while (iter.next()) |raw| {
        const token = std.mem.trim(u8, raw, " \t\r\n");
        const flag = std.meta.stringToEnum(TileFlag, token) orelse
            zhu.panic("unknown tile_flag token: {s}", .{token});
        const rect: zhu.Rect = switch (flag) {
            .SOLID => tile,
            .BLOCK_N => .init(tile.min, .xy(tile.size.x, half)),
            .BLOCK_S => .init(tile.min.addY(half), .xy(tile.size.x, half)),
            .BLOCK_W => .init(tile.min, .xy(half, tile.size.y)),
            .BLOCK_E => .init(tile.min.addX(half), .xy(half, tile.size.y)),
            else => {
                ctx.loaded.tiles[index].marks.insert(switch (flag) {
                    .HAZARD => .hazard,
                    .WATER => .water,
                    .INTERACT => .interact,
                    .ARABLE => .arable,
                    .OCCUPIED => .occupied,
                    else => unreachable,
                });
                continue;
            },
        };
        ctx.loaded.collision.setCellsInRect(rect);
    }
}

fn parseImageLayer(ctx: *const Context, layer: *const tiled.Layer) void {
    const image = zhu.Image.fromRef(.{ .id = layer.image }).?
        .sub(.init(.zero, .xy(layer.width, layer.height)));
    addImage(ctx, layer.offset, image);
}

fn addImage(ctx: *const Context, position: zhu.Vector2, image: zhu.Image) void {
    const vertex = zhu.Vertex.fromImage(position, image);
    ctx.loaded.vertexes.append(ctx.gpa, vertex) catch zhu.oom();
}

fn parseObjectLayer(ctx: *const Context, layer: *const tiled.Layer) void {
    std.debug.assert(layer.visible);
    for (layer.objects) |object| std.debug.assert(object.gid & 0xF0000000 == 0);
    if (layer.isNamed("collider")) {
        for (layer.objects) |object| {
            addSolidRect(ctx, object.rect());
        }
        return;
    }

    for (layer.objects) |object| loadObject(ctx, object);
}

fn loadObject(ctx: *const Context, object: tiled.Object) void {
    // 角色和动物的 Tiled 点位与玩家、YSort 使用同一套脚底坐标。
    const player = object.isType("actor") and object.isNamed("player");
    if (object.point and (player or object.isType("respawn"))) {
        std.debug.assert(ctx.loaded.props.playerSpawn == null);
        ctx.loaded.props.playerSpawn = object.position;
        return;
    }
    if (object.point and object.isType("actor")) return loadActor(ctx, object);
    if (object.point and object.isType("animal")) {
        return loadAnimal(ctx, object);
    }
    if (object.isType("map_trigger")) {
        return loadTrigger(ctx, object);
    }
    if (object.isType("rest")) return loadPopup(ctx, object, .rest);
    if (object.isType("closet")) return loadPopup(ctx, object, .closet);
    if (object.isType("light")) return loadLight(ctx, object);
    if (object.gid != 0) _ = loadProp(ctx, object);
}

fn loadActor(ctx: *const Context, object: tiled.Object) void {
    const recruit = recruitId(object);
    if (recruit) |actorId| {
        if (ctx.world.getResourcePtr(resource.Party).isRecruited(actorId)) return;
    }

    var encounter: ?component.map.Encounter = null;
    if (object.getProperty("battle_troop_id", config.Troop)) |troop| {
        const id = object.getProperty("encounter_id", u32).?;
        std.debug.assert(id > 0);
        const respawn = object.getProperty("respawn_on_map_reload", bool) orelse true;
        const maps = ctx.world.getResourcePtr(Maps);
        if (!respawn and maps.get(ctx.loaded.id).isDefeated(id)) return;
        encounter = .{ .id = id, .troop = troop, .respawnOnReload = respawn };
    }

    const key = if (object.getProperty("actor_id", []const u8)) |id|
        std.mem.cutPrefix(u8, id, "npc.").?
    else
        object.name;
    const id = zhu.enums.fromTag(actor.Character, key);
    const entity = spawn.character(ctx.world, id, object.position);

    if (object.getProperty("wander_radius_override", f32)) |radius| {
        ctx.world.getPtr(entity, actor.Wander).radius = @max(0, radius);
    }
    if (encounter) |value| {
        ctx.world.add(entity, value);
        return;
    }
    if (object.getProperty("shop_id", actor.Shop)) |shop| {
        ctx.world.add(entity, shop);
    }
    if (object.getProperty("quest_offer_id", actor.Quest)) |quest| {
        ctx.world.add(entity, quest);
        ctx.world.add(entity, actor.Interact{});
    }
    if (recruit) |actorId| ctx.world.add(entity, actorId);

    addActorMarker(ctx.world, entity, object.position);
}

fn recruitId(object: tiled.Object) ?actor.Recruit {
    const value = object.getProperty("recruit_actor_id", []const u8);
    const key = std.mem.cutPrefix(u8, value orelse return null, "actor.").?;
    return zhu.enums.fromTag(actor.Recruit, key);
}

fn addActorMarker(world: *World, entity: Entity, position: Position) void {
    if (world.get(entity, ?actor.Shop)) |id| {
        const data = config.Shop.get(id);
        world.add(entity, Marker{
            .kind = .shop,
            .position = position,
            .title = data.title,
            .category = .@"map.type.shop",
            .description = .{ .text = data.greeting },
        });
        return;
    }
    if (world.get(entity, ?actor.Quest)) |id| {
        const data = config.Quest.get(id);
        world.add(entity, Marker{
            .kind = .offer,
            .position = position,
            .title = data.title,
            .category = .@"map.quest.available",
            .description = .{ .text = data.description },
        });
        return;
    }
    if (world.has(entity, actor.Recruit)) {
        const npc = world.get(entity, actor.Npc);
        world.add(entity, Marker{
            .kind = .npc,
            .position = position,
            .title = npc.name.?,
            .category = .@"map.type.npc",
            .description = .{ .text = .@"map.npc.default_description" },
        });
    }
}

fn loadAnimal(ctx: *const Context, object: tiled.Object) void {
    const kind: actor.AnimalEnum = @fromBackingInt(object.hash);
    _ = spawn.animal(ctx.world, kind, object.position);
}

fn loadTrigger(ctx: *const Context, object: tiled.Object) void {
    std.debug.assert(object.size.x > 0 and object.size.y > 0);

    const target = object.getProperty("target_map", []const u8).?;
    const start = object.getProperty("start_offset", []const u8).?;
    const offset = std.meta.stringToEnum(StartOffset, start);
    const rect = object.rect();

    const trigger: Trigger = .{
        .rect = rect,
        .selfId = object.getProperty("self_id", i32).?,
        .targetId = object.getProperty("target_id", i32).?,
        .targetMap = zhu.enums.fromTag(component.map.Id, target),
        .spawn = spawnPosition(rect, offset orelse .none),
    };
    ctx.world.add(ctx.world.createEntity(), trigger);
}

fn linkTrigger(rect: zhu.Rect, target: Id, offset: StartOffset) Trigger {
    return .{
        .rect = rect,
        .selfId = 2,
        .targetId = 2,
        .targetMap = target,
        .spawn = spawnPosition(rect, offset),
    };
}

fn spawnPosition(rect: zhu.Rect, startOffset: StartOffset) zhu.Vector2 {
    const offset = 8;
    const center = rect.center();
    return switch (startOffset) {
        .left => .xy(rect.min.x - offset, center.y),
        .right => .xy(rect.max().x + offset, center.y),
        .top => .xy(center.x, rect.min.y - offset),
        .bottom => .xy(center.x, rect.max().y + offset),
        .none => center,
    };
}

fn loadPopup(ctx: *const Context, object: tiled.Object, popup: OpenPopup) void {
    const entity = ctx.world.createEntity();
    ctx.world.add(entity, object.position);
    ctx.world.add(entity, component.actor.Interact{});
    ctx.world.add(entity, popup);
    ctx.world.add(entity, motion.Shape{
        .rect = object.rect().offset(object.position.neg()),
    });
    if (popup == .rest) {
        const position = object.position.add(object.size.mul(.xy(0.5, 1)));
        ctx.world.add(entity, Marker{
            .kind = .rest,
            .position = position,
            .title = .@"map.rest.title",
            .category = .@"map.type.rest",
            .description = .{ .text = .@"map.rest.description" },
        });
    }
}

fn createProp(world: *World) Entity {
    const entity = world.createEntity();
    world.add(entity, render.Render{ .layer = .actor });
    world.add(entity, render.YSort{});
    world.add(entity, component.map.Preview{});
    return entity;
}

fn propImage(ctx: *const Context, entity: Entity, gid: u32, manual: bool) ?zhu.Image {
    const map = ctx.source;
    const base = map.getSheetAnimator(gid) orelse return map.getImage(gid);
    // 玩法触发的动画停在首帧，交互时再播放一次。
    const animation = base.withLoop(!manual).withPaused(manual);
    ctx.world.add(entity, animation);
    return animation.image();
}

fn tileProduct(animation: ?[]const u8) ?item.Product {
    const name = animation orelse return null;
    const tool = std.meta.stringToEnum(item.Id, name) orelse return null;
    return config.Item.get(tool).hit;
}

fn loadProp(ctx: *const Context, object: tiled.Object) Entity {
    const world = ctx.world;
    const tile = ctx.source.getTile(object.gid).?;
    const entity = createProp(world);
    const animation = tile.getProperty("anim_id", []const u8);
    const image = propImage(ctx, entity, object.gid, animation != null) orelse
        zhu.Image.empty;
    const hasSize = object.size.x > 0 and object.size.y > 0;
    const size = if (hasSize) object.size else image.size;
    const origin = object.position.addY(-size.y);

    // Tiled 对象锚点在左下角，排序优先取碰撞框的最下沿。
    const start = ctx.loaded.areas.items.len;
    var position = object.position;
    if (tile.objectGroup) |group| {
        const topLeft = object.topLeft();
        for (group.objects, 0..) |local, i| {
            addSolidRect(ctx, .init(topLeft.add(local.position), local.size));
            const bottom = origin.y + local.position.y + local.size.y;
            if (i == 0 or bottom > position.y) position.y = bottom;
        }
    }
    const areas = ctx.loaded.areas.items[start..];
    if (areas.len != 0) {
        world.add(entity, SolidRange{ .start = start, .count = areas.len });
    }
    world.add(entity, position);
    world.add(entity, render.Sprite{
        .image = image,
        .offset = origin.sub(position),
        .size = size,
        .flip = object.extend.flipX,
    });

    if (tileProduct(animation)) |product| {
        world.add(entity, product);
        // 树按碰撞范围占格，没有碰撞框时才使用整个对象矩形。
        if (areas.len == 0) setProductTiles(ctx, entity, object.rect());
        for (areas) |area| setProductTiles(ctx, entity, area);
    }
    if (tile.getProperty("obj_type", []const u8)) |kind| {
        if (std.mem.eql(u8, kind, "chest")) loadChest(ctx, entity, object);
    }
    return entity;
}

fn loadChest(ctx: *const Context, entity: Entity, object: tiled.Object) void {
    // 教程的住宅室外种子宝箱由 Lua 发奖，地图中没有物品清单。
    std.debug.assert(ctx.loaded.id == .home_exterior and object.id == 50);
    const rewards = item.Counts.initDefault(0, .{
        .potato_seed = 2,
        .strawberry_seed = 3,
    });
    ctx.world.add(entity, actor.Interact{});
    ctx.world.add(entity, item.Chest{ .items = rewards });
    const rect = object.rect();
    const position = ctx.world.get(entity, Position);
    ctx.world.add(entity, motion.Shape{ .rect = rect.offset(position.neg()) });
    ctx.loaded.getTile(rect.center()).?.set(.chest, entity);
}

fn addSolidRect(ctx: *const Context, rect: zhu.Rect) void {
    std.debug.assert(rect.size.x > 0 and rect.size.y > 0);
    ctx.loaded.areas.append(ctx.gpa, rect) catch zhu.oom();
}

fn loadLight(ctx: *const Context, object: tiled.Object) void {
    const world = ctx.world;
    if (object.isNamed("point")) {
        world.add(createLight(world, object), light.Point{
            .radius = object.getProperty("radius", f32) orelse 96,
        });
    } else if (object.isNamed("spot")) {
        const spot = object.getClass("spot").?;
        std.debug.assert(spot.is("Spotlight"));
        world.add(createLight(world, object), light.Spot{
            .radius = spot.get("radius", f32).?,
            .direction = .fromDegrees(spot.get("direction_deg", f32).?),
        });
    } else if (object.isNamed("emissive")) {
        world.add(createLight(world, object), light.Emissive{
            .size = object.size,
            .intensity = object.getProperty("intensity", f32) orelse 1.0,
        });
    }
}

fn createLight(world: *World, object: tiled.Object) Entity {
    const entity = world.createEntity();
    const day = object.getProperty("day_only", bool) orelse false;
    const night = object.getProperty("night_only", bool) orelse !day;
    world.add(entity, object.position);
    world.add(entity, light.Pending{});
    if (day) world.add(entity, light.Day{});
    if (night) world.add(entity, light.Night{});
    return entity;
}

// 对象层产出按碰撞范围登记；没有碰撞范围时退回到传入矩形。
fn setProductTiles(ctx: *const Context, entity: Entity, rect: zhu.Rect) void {
    var iter = ctx.loaded.grid.indicesInRect(rect);
    while (iter.next()) |index| {
        ctx.loaded.tiles[index].set(.product, entity);
    }
}

test "对象层产出对象按碰撞范围占用格子" {
    const tileSetId = 8765;

    const treeProps = [_]tiled.Property{
        .{ .name = "obj_type", .value = .{ .string = "tree" } },
        .{ .name = "anim_id", .value = .{ .string = "axe" } },
    };
    const collisionObjects = [_]tiled.Object{.{
        .id = 1,
        .gid = 0,
        .name = "",
        .type = "",
        .position = .xy(16, 0),
        .size = .xy(16, 16),
        .point = false,
        .properties = &.{},
    }};
    const objectGroup = tiled.ObjectGroup{
        .visible = true,
        .objects = &collisionObjects,
    };
    const tiles = [_]tiled.Tile{.{
        .id = 0,
        .objectGroup = objectGroup,
        .properties = &treeProps,
        .animation = &.{},
    }};
    const testTileSets = [_]tiled.TileSet{.{
        .id = tileSetId,
        .columns = 0,
        .tileCount = 1,
        .image = 0,
        .tileSize = .xy(32, 16),
        .tiles = &tiles,
    }};
    const objects = [_]tiled.Object{.{
        .id = 1,
        .gid = 1,
        .name = "",
        .type = "",
        .position = .xy(0, 16),
        .size = .xy(32, 16),
        .point = false,
        .properties = &.{},
    }};
    const layers = [_]tiled.Layer{.{
        .id = 1,
        .name = "main",
        .image = 0,
        .type = .object,
        .width = 0,
        .height = 0,
        .offset = .zero,
        .data = &.{},
        .objects = &objects,
    }};
    const data = tiled.Map{
        .grid = .{ .width = 3, .height = 1, .cellSide = 16 },
        .layers = &layers,
        .tileSets = &testTileSets,
        .tileSetRefs = &.{.{ .firstGid = 1, .id = tileSetId }},
    };

    const gpa = std.testing.allocator;
    var world = ecs.World.init(gpa);
    defer world.deinit();

    var current = Map.init(gpa, .school, data.grid);
    defer current.deinit(gpa);
    parseLayers(&.{ .gpa = gpa, .world = &world, .source = &data, .loaded = &current });

    try std.testing.expectEqual(null, current.tiles[0].object);
    try std.testing.expect(current.tiles[1].get(.product) != null);
    try std.testing.expectEqual(null, current.tiles[2].object);
}

test "地图摆件按底边定位生成实体" {
    const imageId = 1234;
    const tileSetId = 5678;

    const tiles = [_]tiled.Tile{
        .{
            .id = imageId,
            .objectGroup = null,
            .properties = &.{},
            .animation = &.{},
        },
    };
    const sets = [_]tiled.TileSet{
        .{
            .id = tileSetId,
            .columns = 0,
            .tileCount = 1,
            .image = imageId,
            .tileSize = .xy(16, 16),
            .tiles = &tiles,
        },
    };
    const testMap = tiled.Map{
        .grid = .{ .width = 1, .height = 1, .cellSide = 16 },
        .layers = &.{},
        .tileSets = &sets,
        .tileSetRefs = &.{.{ .firstGid = 1, .id = tileSetId }},
    };

    var world = World.init(std.testing.allocator);
    defer world.deinit();

    const gpa = world.allocator;
    var current = Map.init(gpa, .home_exterior, testMap.grid);
    defer current.deinit(gpa);
    const ctx = Context{
        .gpa = gpa,
        .world = &world,
        .source = &testMap,
        .loaded = &current,
    };
    const entity = loadProp(&ctx, .{
        .id = 1,
        .gid = 1,
        .name = "",
        .type = "",
        .position = .xy(12, 34),
        .size = .xy(20, 30),
        .point = false,
        .properties = &.{},
    });

    const position = world.get(entity, component.Position);
    const sprite = world.get(entity, render.Sprite);

    try std.testing.expectEqual(12, position.x);
    try std.testing.expectEqual(34, position.y);
    try std.testing.expectEqual(-30, sprite.offset.y);
    try std.testing.expectEqual(20, sprite.size.?.x);
    try std.testing.expectEqual(30, sprite.size.?.y);
}

test "地图摆件优先用碰撞底边作为排序点" {
    const imageId = 1234;
    const tileSetId = 5678;

    const collisions = [_]tiled.Object{.{
        .id = 1,
        .gid = 0,
        .name = "",
        .type = "",
        .position = .xy(2, 12),
        .size = .xy(16, 8),
        .point = false,
        .properties = &.{},
    }};
    const tiles = [_]tiled.Tile{.{
        .id = imageId,
        .objectGroup = .{ .visible = true, .objects = &collisions },
        .properties = &.{},
        .animation = &.{},
    }};
    const sets = [_]tiled.TileSet{.{
        .id = tileSetId,
        .columns = 0,
        .tileCount = 1,
        .image = imageId,
        .tileSize = .xy(20, 40),
        .tiles = &tiles,
    }};
    const testMap = tiled.Map{
        .grid = .{ .width = 1, .height = 1, .cellSide = 16 },
        .layers = &.{},
        .tileSets = &sets,
        .tileSetRefs = &.{.{ .firstGid = 1, .id = tileSetId }},
    };

    var world = World.init(std.testing.allocator);
    defer world.deinit();

    const gpa = world.allocator;
    var current = Map.init(gpa, .home_exterior, testMap.grid);
    defer current.deinit(gpa);
    const ctx = Context{
        .gpa = gpa,
        .world = &world,
        .source = &testMap,
        .loaded = &current,
    };
    const entity = loadProp(&ctx, .{
        .id = 1,
        .gid = 1,
        .name = "",
        .type = "",
        .position = .xy(12, 50),
        .size = .xy(20, 40),
        .point = false,
        .properties = &.{},
    });

    const position = world.get(entity, component.Position);
    const sprite = world.get(entity, render.Sprite);

    try std.testing.expectEqual(12, position.x);
    try std.testing.expectEqual(30, position.y);
    try std.testing.expectEqual(-20, sprite.offset.y);
    try std.testing.expectEqual(10, position.y + sprite.offset.y);
}

const testGrid: spatial.Grid = .{ .width = 10, .height = 12, .cellSide = 16 };

fn initTestMap() Map {
    return Map.init(std.testing.allocator, .school, testGrid);
}

fn testContext(world: *World, current: *Map) Context {
    return .{
        .gpa = world.allocator,
        .world = world,
        .source = &.{ .grid = testGrid },
        .loaded = current,
    };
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

    const ctx = testContext(&world, &current);
    applyTiles(&ctx, &.{.{ .object = .{ .chest = .{ .opened = true } } }});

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

    const ctx = testContext(&world, &current);
    applyTiles(&ctx, &.{.{ .object = .{ .product = 4 } }});

    const product = world.get(entity, item.Product);
    try std.testing.expectEqual(.stone, product.drop.item);
    try std.testing.expectEqual(1, product.drop.count);
    try std.testing.expectEqual(4, product.health);
}

test "恢复已移除的产出对象时只清除它自己的阻挡" {
    const gpa = std.testing.allocator;
    var world = ecs.World.init(gpa);
    defer world.deinit();

    var current = Map.init(gpa, .school, testGrid);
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

    const ctx = testContext(&world, &current);
    applyTiles(&ctx, &.{.{ .object = .gone }});

    try std.testing.expectEqual(null, current.tiles[0].object);
    try std.testing.expectEqual(.product, current.tiles[0].gone);
    try std.testing.expect(!world.has(entity, item.Product));
    try std.testing.expect(!current.collision.overlaps(productArea));
    try std.testing.expect(current.collision.overlaps(neighborArea));
}
