const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const resource = @import("resource.zig");
const spawn = @import("spawn.zig");
const loader = @import("loader.zig");
const render = @import("render.zig");
const save = @import("save.zig");
const system = @import("system/system.zig");
const battle = @import("battle.zig");
const title = @import("title.zig");
const ui = @import("ui/ui.zig");

const World = ecs.World;
const actor = component.actor;
const MapId = component.map.Id;
const Transition = component.map.Transition;
const Encounter = component.map.Encounter;
const Trigger = component.map.Trigger;
const defaultZoom: f32 = 2;

const Scene = enum { title, play, battle };

pub var world: World = undefined;
var mapArena: std.heap.ArenaAllocator = undefined;
var fade: zhu.extend.widget.Fade = .init(0.15);
var current: Scene = .title;
var pending: ?Entry = null;

const Entry = union(enum) {
    start,
    load,
    respawn: actor.Facing,
    trigger: Transition,

    fn mapId(self: @This()) MapId {
        return switch (self) {
            .start => .home_exterior,
            .respawn => .home_interior,
            .load => save.mapId(),
            .trigger => |trigger| trigger.target,
        };
    }
};

pub fn init(allocator: std.mem.Allocator) void {
    mapArena = .init(allocator);
    resource.settings = .load();
    world = World.init(allocator);
    world.addResource(mapArena.allocator());
    world.addResource(resource.Clock{});
    world.addResource(resource.Maps{});
    world.addResource(resource.Avatar{});
    world.addResource(resource.Inventory{});
    world.addResource(resource.Notice{});
    world.addResource(resource.Party.init());
    world.addResource(resource.Quest{});

    zhu.touch.gesture.setEnabled(&.{.pinch}, true);

    loader.init(allocator);
    ui.init();
    title.init();
    battle.init();
    render.init();
    title.enter();
}

pub fn deinit() void {
    pending = null;
    render.deinit();
    battle.deinit();
    loader.deinit();
    world.getResourcePtr(resource.Maps).deinit(world.allocator);
    save.deinit();
    world.deinit();
    mapArena.deinit();
}

pub fn update(delta: f32) void {
    if (updateFade(delta)) return;

    switch (current) {
        .title => {
            const req = title.update(&world, delta) orelse return;
            pending = if (req == .start) .start else .load;
        },
        .play => if (ui.update(&world, delta)) |req| switch (req) {
            // 阻止界面上的新触点触发游戏镜头的双指缩放。
            .block, .sync => {
                if (req == .sync) syncWorld();
                return zhu.touch.block();
            },
            .title => return enterTitle(),
            .load => pending = .load,
        } else {
            updateZoom();
            system.update(&world, delta);
            render.update(&world);
            if (world.current(Encounter)) |enemy| {
                current = .battle;
                zhu.music.play(.battle, .{ .fadeIn = 0.2 });
                battle.enter(&world, enemy);
                return;
            }
            const trigger = world.get(actor.Player, ?Transition);
            pending = .{ .trigger = trigger orelse return };
        },
        .battle => {
            const outcome = battle.update(&world, delta);
            if (outcome == .ongoing) return;
            if (outcome != .defeat) {
                current = .play;
                zhu.music.play(.farm, .{ .fadeIn = 0.2 });
                syncWorld();
                return;
            }
            pending = .{ .respawn = world.get(actor.Player, actor.Actor).facing };
        },
    }

    const next = pending orelse return;
    fade.fadeOut();
    loader.fetch(next.mapId());
}

pub fn draw() void {
    if (pending != null and fade.alpha() == 1) {
        zhu.batch.beginDraw(.black, .{});
        _ = zhu.batch.useCamera(.window);
        const pos = zhu.camera.windowRect().center();
        zhu.text.drawI18n(.@"scene.loading", pos, .{ .anchor = .center });
        return;
    }

    switch (current) {
        .title => title.draw(),
        .play => {
            render.draw(&world);
            ui.draw(&world);
        },
        .battle => battle.draw(),
    }

    fade.draw(zhu.camera.windowRect(), .black);
}

fn updateFade(delta: f32) bool {
    if (!fade.active()) return false;
    const event = fade.update(delta);
    const next = pending orelse return true;
    if (fade.alpha() < 1) return true;
    if (event == .covered) {
        if (next == .trigger or next == .respawn) {
            world.getResourcePtr(resource.Maps).capture(&world);
        }
        if (current != .title) unloadMap(.retain_capacity);
        switch (next) {
            .start => startPlay(),
            .load => save.restoreGlobals(&world),
            .respawn => world.getResourcePtr(resource.Party).rest(24),
            .trigger => {},
        }
    }

    const map = loader.load(&world, next.mapId()) orelse return true;
    pending = null;
    world.addResource(map);

    if (next == .start or next == .load) {
        world.addResource(resource.PlayerLight{});
        ui.reset();
    }

    if (current != .play) {
        if (current == .title) {
            title.exit();
            zhu.camera.main.scale = .all(defaultZoom);
        }
        zhu.music.play(.farm, .{ .fadeIn = 0.2 });
        current = .play;
    }
    enterMap(next);
    if (next == .start) {
        const notice = world.getResourcePtr(resource.Notice);
        notice.normal().show(zhu.i18n.get(.@"dialogue.home_exterior.first_enter"));
    }
    fade.fadeIn();
    return true;
}

fn unloadMap(mode: std.heap.ArenaAllocator.ResetMode) void {
    world.removeResource(resource.Map);
    world.resetKeepResources();
    _ = mapArena.reset(mode);
}

fn enterTitle() void {
    ui.reset();
    unloadMap(.free_all);
    title.enter();
    current = .title;
}

fn startPlay() void {
    world.getResourcePtr(resource.Clock).reset();
    world.getResourcePtr(resource.Party).reset();
    world.getResourcePtr(resource.Quest).reset();
    world.getResourcePtr(resource.Maps).reset(world.allocator);

    const inv = world.getResourcePtr(resource.Inventory);
    inv.reset();
    inv.gold = 300;
    _ = inv.add(.hoe, 1);
    _ = inv.add(.water, 1);
    _ = inv.add(.pickaxe, 1);
    _ = inv.add(.axe, 1);
    _ = inv.add(.sickle, 1);
    // 初始药水只放入背包，不自动绑定到快捷栏。
    _ = inv.bag.store.add(.potion, 3);
}

fn updateZoom() void {
    const ratio = zhu.touch.gesture.pinch orelse 1;
    const currentZoom = zhu.camera.main.scale.x;
    const nextZoom = currentZoom * ratio + zhu.mouse.takeScrollY() * 0.15;
    const reset = zhu.key.pressed(.MOUSE_MIDDLE);
    const zoom = if (reset) defaultZoom else std.math.clamp(nextZoom, 1.6, 3);
    if (zoom == currentZoom) return;

    const halfView = zhu.camera.windowRect().center();
    const center = zhu.camera.main.toWorld(halfView);
    zhu.camera.main.scale = .all(zoom);
    zhu.camera.main.position = center.sub(halfView.div(zhu.camera.main.scale));
    zhu.camera.clampBound();
}

fn enterMap(entry: Entry) void {
    world.getResourcePtr(resource.Notice).reset();
    const loaded = world.getResourcePtr(resource.Map);
    zhu.camera.bound = loaded.grid.size();

    const position, const facing = switch (entry) {
        .start => .{ loaded.props.playerSpawn.?, actor.Facing.down },
        .respawn => |facing| .{ loaded.props.playerSpawn.?, facing },
        .load => blk: {
            const player = save.takePlayer();
            break :blk .{ player.position, player.facing };
        },
        .trigger => |req| .{ triggerPosition(req.targetId), req.facing },
    };
    spawn.player(&world, position, facing);
    zhu.camera.directFollow(position);
    syncWorld();
}

fn syncWorld() void {
    system.sync(&world);
    render.update(&world);
}

fn triggerPosition(targetId: i32) zhu.Vector2 {
    var query = world.query(.{Trigger});
    while (query.next()) |row| {
        const trigger = row.get(Trigger);
        if (trigger.selfId == targetId) return trigger.spawn;
    }
    zhu.panic("missing map trigger {}", .{targetId});
}
