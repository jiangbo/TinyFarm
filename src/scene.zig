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
const Entry = union(enum) { start, saved: save.Player, trigger: Transition };

pub var world: World = undefined;
var allocator: std.mem.Allocator = undefined;
var fade: zhu.extend.widget.Fade = .init(0.15);
var current: Scene = .title;
var pending: ?union(enum) {
    start,
    load,
    trigger: Transition,

    fn mapId(self: @This()) MapId {
        return switch (self) {
            .start => .home_exterior,
            .load => save.cachedMapId(),
            .trigger => |trigger| trigger.target,
        };
    }
} = null;

pub fn init(allocator_: std.mem.Allocator) void {
    allocator = allocator_;

    world = World.init(allocator);
    world.addResource(resource.Clock{});
    world.addResource(resource.Avatar{});
    world.addResource(resource.Inventory{});
    world.addResource(resource.Notice{});
    world.addResource(resource.Party.init());
    world.addResource(resource.Quest{});
    world.addResource(resource.Settings.load());

    zhu.touch.gesture.setEnabled(&.{.pinch}, true);

    loader.init(allocator);
    ui.init();
    title.init();
    render.init();
    title.enter(&world);
}

pub fn deinit() void {
    pending = null;
    render.deinit();
    loader.deinit(&world);
    save.deinit(allocator);
    world.deinit();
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
            render.update(&world, allocator);
            if (world.current(Encounter) != null) {
                current = .battle;
                ui.enterBattle();
                return;
            }
            const trigger = world.get(actor.Player, ?Transition);
            pending = .{ .trigger = trigger orelse return };
        },
        .battle => {
            if (!ui.battle.update(&world)) return;
            current = .play;
            syncWorld();
            return;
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
        .title => {
            zhu.batch.beginDraw(.black, .{});
            title.draw(&world);
        },
        .play => {
            render.draw(&world);
            ui.draw(&world);
        },
        .battle => {
            render.draw(&world);
            const enemy = world.current(Encounter).?;
            const encounter = world.get(enemy, Encounter);
            ui.battle.draw(encounter.troop.name());
        },
    }

    fade.draw(zhu.camera.windowRect(), .black);
}

fn updateFade(delta: f32) bool {
    if (!fade.active()) return false;
    const event = fade.update(delta);
    const next = pending orelse return true;
    if (fade.alpha() < 1) return true;
    if (event == .covered) {
        if (next == .trigger) save.captureMap(allocator, &world);
        loader.unload(&world);
        switch (next) {
            .start => startPlay(),
            .load => save.restoreGlobals(allocator, &world),
            .trigger => {},
        }
    }

    const map = loader.load(&world, next.mapId()) orelse return true;
    pending = null;
    world.addResource(map);

    const entry: Entry = switch (next) {
        .start => .start,
        .load => .{ .saved = save.takePlayer() },
        .trigger => |trigger| .{ .trigger = trigger },
    };
    if (entry != .trigger) {
        world.getResource(resource.Settings).lightOn = false;
        ui.reset();
    }

    if (current == .title) {
        title.exit();
        zhu.camera.main.scale = .all(defaultZoom);
        zhu.music.play(.farm, .{ .fadeIn = 0.2 });
        current = .play;
    }
    enterMap(entry);
    if (entry == .start) {
        const notice = world.getResource(resource.Notice);
        notice.normal().show(zhu.i18n.get(.@"dialogue.home_exterior.first_enter"));
    }
    fade.fadeIn();
    return true;
}

fn enterTitle() void {
    ui.reset();
    loader.unload(&world);
    title.enter(&world);
    current = .title;
}

fn startPlay() void {
    // 新游戏从固定初始地图和基础工具开始。
    world.getResource(resource.Clock).reset();
    world.getResource(resource.Party).reset();
    world.getResource(resource.Quest).reset();
    save.resetMaps(allocator);

    const inv = world.getResource(resource.Inventory);
    inv.reset();
    inv.gold = 300;
    _ = inv.add(.hoe, 1);
    _ = inv.add(.water, 1);
    _ = inv.add(.pickaxe, 1);
    _ = inv.add(.axe, 1);
    _ = inv.add(.sickle, 1);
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
    world.getResource(resource.Notice).reset();
    const loaded = world.getResource(resource.Map);
    save.applyMap(allocator, &world, loaded);
    zhu.camera.bound = loaded.grid.size();

    const position, const facing = switch (entry) {
        .start => .{ loaded.props.playerSpawn.?, actor.Facing.down },
        .saved => |player| .{ player.position, player.facing },
        .trigger => |req| .{ triggerPosition(req.targetId), req.facing },
    };
    spawn.player(&world, position, facing);
    zhu.camera.directFollow(position);
    syncWorld();
}

fn syncWorld() void {
    system.sync(&world);
    render.update(&world, allocator);
}

fn triggerPosition(targetId: i32) zhu.Vector2 {
    var query = world.query(.{Trigger});
    while (query.next()) |row| {
        const trigger = row.get(Trigger);
        if (trigger.selfId == targetId) return trigger.spawn;
    }
    zhu.panic("missing map trigger {}", .{targetId});
}
