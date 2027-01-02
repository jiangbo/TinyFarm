const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");
const State = @import("State.zig");
const spawn = @import("spawn.zig");
const widget = zhu.extend.widget;

const World = ecs.World;
const ButtonGroup = widget.ButtonGroup;
const ActorId = resource.Party.ActorId;
const Item = config.Item;
const ItemId = Item.Id;

const StatStyle = struct {
    position: zhu.Vector2,
    label: zhu.i18n.Name,
    color: zhu.Color,
};

const layout: struct {
    panel: widget.Panel,
    overlay: widget.Panel,
    backButton: widget.Button,
    continueButton: widget.Button,
    defeat: struct {
        panel: zhu.Rect,
        title: widget.Label,
        card: zhu.Rect,
        messages: [3]widget.Label,
        button: zhu.Vector2,
    },
    victory: struct {
        panel: zhu.Rect,
        title: widget.Label,
        card: zhu.Rect,
        label: widget.Label,
        value: widget.Label,
        rowStep: f32,
        empty: widget.Label,
        icon: zhu.Rect,
        item: widget.Label,
        count: widget.Label,
        itemStep: f32,
        member: widget.Label,
        stats: widget.Label,
        levelStep: f32,
        button: zhu.Vector2,
    },
    topStatus: struct {
        area: zhu.Rect,
        turn: widget.Label,
        result: widget.Label,
    },
    log: struct {
        area: zhu.Rect,
        text: zhu.text.Option,
        damage: zhu.Color,
        recovery: zhu.Color,
        status: zhu.Color,
        system: zhu.Color,
    },
    party: struct {
        position: zhu.Vector2,
        step: f32,
        focusDuration: f32,
        currentOffset: zhu.Vector2,
        currentBorder: zhu.batch.LineOption,
        pulseColor: zhu.Color,
        pulsePeriod: f64,
        card: widget.Panel,
        nameRect: zhu.Rect,
        name: zhu.text.Option,
        portrait: zhu.Rect,
        hp: StatStyle,
        mp: StatStyle,
        stat: struct {
            title: widget.Label,
            value: widget.Label,
            bar: widget.Panel,
        },
    },
    command: struct {
        highlightDuration: f32,
        cursorPeriod: f64,
        cursorMinAlpha: f32,
        cursor: zhu.Color,
        cursorGap: f32,
        padding: f32,
        selectedPadding: f32,
        selected: zhu.Color,
        pressed: zhu.Color,
        disabled: zhu.Color,
        text: zhu.text.Option,
        listText: zhu.text.Option,
        sublabel: widget.Label,
    },
    partyMenu: ButtonGroup,
    actorMenu: ButtonGroup,
    listMenu: struct {
        position: zhu.Vector2,
        noSkills: zhu.i18n.Name,
        noItems: zhu.i18n.Name,
        buttons: ButtonGroup,
        empty: widget.Label,
    },
} = @import("menu.zon");

const panelOrigin = layout.panel.position;
const listOrigin = panelOrigin.add(layout.listMenu.position);

const Menu = enum { party, actor, target, skill, item };
const maxBattleItems = blk: {
    var count: usize = 0;
    for (std.enums.values(ItemId)) |id| {
        if (Item.get(id).battleUse != null) count += 1;
    }
    break :blk count;
};
const maxSkills = blk: {
    var count: usize = 0;
    for (std.enums.values(ActorId)) |id| {
        count = @max(count, config.Actor.get(id).skills.len);
    }
    break :blk count;
};
const maxCommands = @max(
    layout.partyMenu.items.len,
    layout.actorMenu.items.len,
    maxBattleItems,
    maxSkills,
    spawn.maxMonsters,
    resource.Party.maxSlots,
);

// 队伍指令 → 角色指令 → 技能或物品 → 目标。
var menuStack: [4]Menu = undefined;
var depth: usize = 0;
var backButton: widget.Button = undefined;
var highlight: [maxCommands]f32 = undefined;
var focusTimer: zhu.Timer = .init(layout.party.focusDuration);

const Cursor = struct {
    command: ?usize = null,
    skill: ?usize = null,
    item: ?ItemId = null,
    target: ?struct { side: spawn.Side, index: usize } = null,
};

var cursors: std.EnumArray(ActorId, Cursor) = .initFill(.{});
var fightRound: ?u32 = null;

pub fn enter() void {
    cursors = .initFill(.{});
    fightRound = null;
    log.count = 0;
}

pub fn beginTurn(world: *const World) void {
    depth = 0;
    const id = State.actingMemberId(world) orelse return;
    focusTimer.restart();
    const round = world.getResource(spawn.Round);
    if (fightRound != round.number) {
        partyMenu.buttons.reset();
        push(.party);
    } else {
        pushList(.actor, &actorMenu.buttons, cursors.get(id).command);
    }
}

pub fn showResult(world: *World, result: ?State.Result) void {
    const action = result orelse {
        log.add(layout.log.damage, .@"battle.log.action_failed", .{});
        return;
    };
    depth = 0;
    world.clearCurrent(spawn.Targeted);
    log.record(world, action);
}

pub fn update(world: *World, delta: f32) ?State.Action {
    defer syncTarget(world);
    focusTimer.update(delta);
    if (depth > 1 and backButton.update(panelOrigin, .{})) {
        pop();
        return null;
    }
    var request: ?State.Action = null;
    switch (currentMenu()) {
        .party => return partyMenu.update(world, delta),
        .actor => request = actorMenu.update(world, delta),
        .target => request = targetMenu.update(world, delta),
        .skill => skillMenu.update(world, delta),
        .item => itemMenu.update(world, delta),
    }
    if (request != null) fightRound = world.getResource(spawn.Round).number;
    return request;
}

pub fn draw(world: *const World) void {
    drawTopStatus(world);
    log.draw();
    layout.panel.draw(.zero);
    const style = layout.party;
    const origin = panelOrigin.add(style.position);
    const members, _ = world.slice(ActorId);
    for (members, 0..) |entity, i| {
        const x = @as(f32, @floatFromInt(i)) * style.step;
        drawMember(world, entity, origin.addX(x));
    }
    if (depth == 0) return;
    if (depth > 1) backButton.draw(panelOrigin);
    switch (currentMenu()) {
        .party => partyMenu.draw(),
        .actor => actorMenu.draw(),
        .target => targetMenu.draw(world),
        .skill => skillMenu.draw(world),
        .item => itemMenu.draw(),
    }
}

fn currentMenu() Menu {
    return menuStack[depth - 1];
}

fn push(menu: Menu) void {
    menuStack[depth] = menu;
    depth += 1;
    backButton = layout.backButton;
    backButton.style = layout.continueButton.style;
    highlight = @splat(0);
}

// 光标记忆只影响列表初选，目标确认仍需读取本次选中的技能或物品。
fn pushList(menu: Menu, buttons: *ButtonGroup, selected: ?usize) void {
    buttons.reset();
    push(menu);
    if (!resource.settings.battle.cursorMemory) return;
    const i = selected orelse return;
    if (i < buttons.itemCount() and !buttons.isDisabled(i)) buttons.selected = i;
}

fn pop() void {
    depth -= 1;
    highlight = @splat(0);
}

fn focused(state: widget.Button.State) bool {
    return state != .normal and state != .disabled;
}

fn select(buttons: *ButtonGroup) ?usize {
    const nav = widget.Nav.read(.press).linear(.vertical);
    return buttons.update(listOrigin, .{ .nav = nav }).clicked;
}

fn updateHighlight(buttons: *const ButtonGroup, delta: f32) void {
    const step = delta / layout.command.highlightDuration;
    for (0..buttons.itemCount()) |i| {
        const target: f32 = if (focused(buttons.buttonState(i))) 1 else 0;
        highlight[i] = zhu.approach(highlight[i], target, step);
    }
}

fn drawButtons(buttons: *const ButtonGroup) void {
    for (buttons.items, 0..) |button, i| {
        const row = beginRow(buttons, panelOrigin, i, layout.command.text);
        row.name.drawText(button.label.toText(), row.origin);
    }
}

const Row = struct {
    origin: zhu.Vector2,
    name: widget.Label,
    value: widget.Label,
};

fn beginRow(
    group: *const ButtonGroup,
    base: zhu.Vector2,
    i: usize,
    text: zhu.text.Option,
) Row {
    const style = layout.command;
    const rect = group.itemShape(base, i).rect;
    const progress = zhu.ease.cubeOut(highlight[i]);
    const padding = std.math.lerp(style.padding, style.selectedPadding, progress);
    const origin = rect.min.addX(padding);
    const y = rect.size.y * 0.5;
    const state = group.buttonState(i);
    if (zhu.input.lastDevice == .touch) {
        const background = layout.continueButton.style.get(state).paint;
        background.draw(.{ .rect = rect }, null);
    }
    var color = text.color.mix(style.selected, progress);
    if (state == .disabled) color = style.disabled;
    if (state == .pressed) color = style.pressed;
    if (focused(state)) {
        const blink = zhu.time.pingPong(style.cursorPeriod);
        const alpha = std.math.lerp(1, style.cursorMinAlpha, blink);
        const cursor = style.cursor.withAlpha(alpha);
        zhu.text.draw(">", origin.addY(y), text.with(.color, cursor));
    }
    const gap = zhu.text.measure(">", text).x + style.cursorGap;
    var value = style.sublabel;
    const tint = value.option.color.mix(style.selected, progress);
    value.option.color = if (state == .disabled) style.disabled else tint;
    return .{
        .origin = origin,
        .name = .{ .position = .xy(gap, y), .option = text.with(.color, color) },
        .value = value,
    };
}

const partyMenu = struct {
    const Command = enum(u16) { fight, escape };

    var buttons = layout.partyMenu;

    fn update(world: *const World, delta: f32) ?State.Action {
        const nav = widget.Nav.read(.press);
        const result = buttons.update(panelOrigin, .{ .nav = nav });
        updateHighlight(&buttons, delta);
        switch (result.to(Command) orelse return null) {
            .fight => {
                const id = State.actingMemberId(world).?;
                pushList(.actor, &actorMenu.buttons, cursors.get(id).command);
            },
            .escape => return .escape,
        }
        return null;
    }

    fn draw() void {
        drawButtons(&buttons);
    }
};

const actorMenu = struct {
    const Command = enum(u16) { attack, skill, guard, item };

    var buttons = layout.actorMenu;

    fn update(world: *const World, delta: f32) ?State.Action {
        const nav = widget.Nav.read(.press);
        const result = buttons.update(panelOrigin, .{ .nav = nav });
        updateHighlight(&buttons, delta);
        const command = result.to(Command) orelse return null;
        cursors.getPtr(State.actingMemberId(world).?).command = result.clicked;
        switch (command) {
            .attack => targetMenu.enter(world, .oneEnemy),
            .skill => skillMenu.enter(world),
            .item => itemMenu.enter(world),
            .guard => return .guard,
        }
        return null;
    }

    fn draw() void {
        drawButtons(&buttons);
    }
};

fn syncTarget(world: *World) void {
    if (currentMenu() == .target) {
        const buttons = &targetMenu.buttons;
        if (buttons.hovered() orelse buttons.selected) |index| {
            world.setCurrent(targetMenu.targets(world)[index], spawn.Targeted);
            return;
        }
    }
    world.clearCurrent(spawn.Targeted);
}

const targetMenu = struct {
    var buttons = layout.listMenu.buttons;
    var side: spawn.Side = undefined;

    // 倒下的单位保留实体，只有 Turn 按敏捷排序，目标列表保持入场顺序。
    fn targets(world: *const World) []const ecs.Entity {
        return switch (side) {
            .party => world.slice(ActorId)[0],
            .enemy => world.slice(spawn.Enemy)[0],
        };
    }

    fn enter(world: *const World, scope: config.Scope) void {
        side = switch (scope) {
            .oneEnemy => .enemy,
            .oneAlly => .party,
        };
        const units = targets(world);
        buttons.grid.count = units.len;
        for (units, 0..) |entity, i| {
            buttons.setDisabled(i, world.get(entity, spawn.Vitals).hp <= 0);
        }

        const previous = cursors.get(State.actingMemberId(world).?).target;
        var selected: ?usize = null;
        if (previous) |target| {
            if (target.side == side) selected = target.index;
        }
        pushList(.target, &buttons, selected);
    }

    fn update(world: *const World, delta: f32) ?State.Action {
        const selected = select(&buttons);
        updateHighlight(&buttons, delta);
        const index = selected orelse return null;
        const actor = State.actingMemberId(world).?;
        const cursor = cursors.getPtr(actor);
        const entity = targets(world)[index];
        cursor.target = .{ .side = side, .index = index };
        switch (menuStack[depth - 2]) {
            .actor => return .{ .attack = entity },
            .skill => {
                const id = config.Actor.get(actor).skills[cursor.skill.?];
                return .{ .skill = .{ .id = id, .target = entity } };
            },
            .item => return .{ .item = .{ .id = cursor.item.?, .target = entity } },
            else => unreachable,
        }
    }

    fn draw(world: *const World) void {
        for (targets(world), 0..) |entity, i| {
            const row = beginRow(&buttons, listOrigin, i, layout.command.listText);
            row.name.drawText(spawn.unitName(world, entity), row.origin);
            if (buttons.isDisabled(i)) {
                row.value.drawI18n(.@"battle.target.ko", row.origin);
            } else {
                const vitals = world.get(entity, spawn.Vitals);
                const args = .{ vitals.displayHp, vitals.maxHp };
                row.value.drawFmt("{d}/{d}", args, row.origin);
            }
        }
    }
};

const skillMenu = struct {
    var buttons = layout.listMenu.buttons;

    fn enter(world: *const World) void {
        const actor = State.currentActor(world);
        const member = world.get(actor, ActorId);
        const mp = world.get(actor, spawn.Vitals).mp;
        const skills = config.Actor.get(member).skills;
        buttons.grid.count = skills.len;
        for (skills, 0..) |id, i| {
            buttons.setDisabled(i, mp < config.Skill.get(id).mpCost);
        }
        pushList(.skill, &buttons, cursors.get(member).skill);
    }

    fn update(world: *const World, delta: f32) void {
        const selected = select(&buttons);
        updateHighlight(&buttons, delta);
        const index = selected orelse return;
        const id = State.actingMemberId(world).?;
        cursors.getPtr(id).skill = index;
        const actor = config.Actor.get(id);
        targetMenu.enter(world, config.Skill.get(actor.skills[index]).scope);
    }

    fn draw(world: *const World) void {
        const actor = State.actingMemberId(world).?;
        const list = layout.listMenu;
        const skills = config.Actor.get(actor).skills;
        if (skills.len == 0) return list.empty.drawI18n(list.noSkills, panelOrigin);
        for (skills, 0..) |id, i| {
            const row = beginRow(&buttons, listOrigin, i, layout.command.listText);
            const skill = config.Skill.get(id);
            row.name.drawI18n(skill.name, row.origin);
            if (buttons.isDisabled(i)) {
                row.value.drawI18nNamed(.@"battle.skill.low_mp", .{
                    .cost = skill.mpCost,
                }, row.origin);
            } else {
                row.value.drawFmt("MP {d}", .{skill.mpCost}, row.origin);
            }
        }
    }
};

const itemMenu = struct {
    var buttons = layout.listMenu.buttons;
    var items: [maxBattleItems]Item.Stack = undefined;

    fn enter(world: *const World) void {
        const inventory = world.getResourcePtr(resource.Inventory);
        const lastItem = cursors.get(State.actingMemberId(world).?).item;
        var len: usize = 0;
        var selected: ?usize = null;
        for (std.enums.values(ItemId)) |id| {
            if (Item.get(id).battleUse == null) continue;
            const count = inventory.bag.count(id);
            if (count == 0) continue;
            if (id == lastItem) selected = len;
            items[len] = .init(id, @intCast(count));
            len += 1;
        }
        buttons.grid.count = len;
        pushList(.item, &buttons, selected);
    }

    fn update(world: *const World, delta: f32) void {
        const selected = select(&buttons);
        updateHighlight(&buttons, delta);
        const index = selected orelse return;
        const id = items[index].item;
        cursors.getPtr(State.actingMemberId(world).?).item = id;
        targetMenu.enter(world, Item.get(id).battleUse.?.scope);
    }

    fn draw() void {
        const list = layout.listMenu;
        const visible = items[0..buttons.itemCount()];
        if (visible.len == 0) return list.empty.drawI18n(list.noItems, panelOrigin);
        for (visible, 0..) |stack, i| {
            const row = beginRow(&buttons, listOrigin, i, layout.command.listText);
            row.name.drawI18n(Item.get(stack.item).name, row.origin);
            row.value.drawFmt("x{d}", .{stack.count}, row.origin);
        }
    }
};

fn drawTopStatus(world: *const World) void {
    const view = layout.topStatus;
    const origin = view.area.min;
    const old = zhu.batch.useScissor(view.area);
    defer _ = zhu.batch.useScissor(old);

    const phase = world.getResourcePtr(State.Phase);
    const outcome: State.Outcome = switch (phase.*) {
        .choose => .ongoing,
        .acting => |result| result.next,
        .victory => .victory,
        .defeat => .defeat,
        .escaped => .escaped,
    };
    if (outcome == .ongoing) {
        const entity = switch (phase.*) {
            .acting => |result| result.next.ongoing.actor,
            else => State.currentActor(world),
        };
        const name = spawn.unitName(world, entity);
        const side = zhu.i18n.get(switch (State.sideOf(world, entity)) {
            .party => .@"battle.side.player",
            .enemy => .@"battle.side.enemy",
        });
        const args = .{ .unit = name, .side = side };
        view.turn.drawI18nNamed(.@"battle.turn.unit", args, origin);
    } else {
        view.turn.drawI18n(.@"battle.turn.none", origin);
    }

    const status: zhu.i18n.Name = switch (outcome) {
        .victory => .@"battle.outcome.victory",
        .defeat => .@"battle.outcome.defeat",
        .escaped => .@"battle.outcome.escaped",
        .ongoing => menuPrompt(),
    };
    const args = .{ .status = zhu.i18n.get(status) };
    view.result.drawI18nNamed(.@"battle.result.format", args, origin);
}

fn menuPrompt() zhu.i18n.Name {
    if (depth == 0) return .@"battle.status.choose_action";
    return switch (currentMenu()) {
        .party, .actor => .@"battle.status.choose_action",
        .skill => .@"battle.status.choose_skill",
        .item => .@"battle.status.choose_item",
        .target => .@"battle.status.choose_target",
    };
}

const log = struct {
    const style = layout.log;
    const Line = struct {
        buffer: [192]u8,
        len: usize,
        color: zhu.Color,
    };
    var lines: [3]Line = undefined;
    var count: usize = 0;

    fn add(color: zhu.Color, key: zhu.i18n.Name, args: anytype) void {
        if (count == lines.len) {
            std.mem.copyForwards(Line, lines[0 .. count - 1], lines[1..]);
            count -= 1;
        }
        const line = &lines[count];
        line.len = zhu.i18n.format(&line.buffer, key, args).len;
        line.color = color;
        count += 1;
    }

    fn record(world: *const World, result: State.Result) void {
        const actor = spawn.unitName(world, State.currentActor(world));
        const normal = style.text.color;
        if (result.action == .guard) {
            return add(normal, .@"battle.log.guard", .{ .actor = actor });
        }
        if (result.action == .escape) {
            add(normal, .@"battle.log.escape", .{ .actor = actor });
            if (result.next == .escaped) {
                add(style.system, .@"battle.log.escaped", .{});
            } else {
                add(style.damage, .@"battle.log.escape_failed", .{});
            }
            return;
        }

        const entity = result.action.target().?;
        const target = world.get(entity, spawn.ActionTarget);
        const name = spawn.unitName(world, entity);
        switch (result.action) {
            .attack => add(normal, .@"battle.log.attack", .{
                .actor = actor,
                .target = name,
            }),
            .skill => |skill| {
                const label = zhu.i18n.get(config.Skill.get(skill.id).name);
                add(normal, .@"battle.log.use", .{ .actor = actor, .name = label });
            },
            .item => |item| {
                const label = zhu.i18n.get(Item.get(item.id).name);
                add(normal, .@"battle.log.use", .{ .actor = actor, .name = label });
            },
            .guard, .escape => unreachable,
        }
        if (target.hpChange < 0) {
            var key: zhu.i18n.Name = .@"battle.log.damage";
            if (target.guarded) key = .@"battle.log.guarded_damage";
            add(style.damage, key, .{ .target = name, .amount = -target.hpChange });
        } else if (target.hpChange > 0) {
            add(style.recovery, .@"battle.log.recovery", .{
                .target = name,
                .amount = target.hpChange,
            });
        }
        if (world.get(entity, spawn.Vitals).hp == 0) {
            add(style.system, .@"battle.log.defeated", .{ .target = name });
        } else if (target.addedStatus) |status| {
            const label = zhu.i18n.get(switch (status) {
                .stun => .@"state.stun.name",
                .poison => .@"state.poison.name",
            });
            add(style.status, .@"battle.log.status", .{
                .target = name,
                .status = label,
            });
        }
    }

    fn draw() void {
        if (count == 0) return;
        const area = style.area;
        const old = zhu.batch.useScissor(area);
        defer _ = zhu.batch.useScissor(old);
        const step = area.size.y / lines.len;
        var pos = area.min.addXY(area.size.x, step / 2);
        for (lines[0..count]) |*line| {
            const option = style.text.with(.color, line.color);
            zhu.text.draw(line.buffer[0..line.len], pos, option);
            pos = pos.addY(step);
        }
    }
};

const koOpacity = 0.5;

fn drawMember(world: *const World, entity: ecs.Entity, base: zhu.Vector2) void {
    const style = layout.party;
    const name = spawn.unitName(world, entity);
    const member = world.get(entity, spawn.Vitals);
    const ko = member.displayHp <= 0;
    var pos = base;
    var card = style.card;
    var label = style.name;
    var portraitColor: zhu.Color = .white;
    if (ko) {
        card.paint.color = card.paint.color.scaleAlpha(koOpacity);
        label.color = zhu.Color.rgb(102, 102, 102).scaleAlpha(koOpacity);
        portraitColor = portraitColor.scaleAlpha(koOpacity);
    } else if (world.current(spawn.Turn) == entity) {
        const progress = focusTimer.ease(.cubeOut);
        pos = pos.add(style.currentOffset.scale(progress));
        var border = style.currentBorder;
        label.color = border.color;
        const pulse = zhu.ease.smoothstep(zhu.time.pingPong(style.pulsePeriod));
        border.color = border.color.mix(style.pulseColor, pulse).scaleAlpha(progress);
        card.paint.border = border;
    }
    card.draw(pos);
    const rect = style.nameRect.offset(pos);
    _ = zhu.text.drawIn(name, rect, label);

    const portrait = style.portrait.offset(pos);
    const image = world.get(entity, spawn.Portrait).image;
    zhu.batch.drawImageRect(image, portrait, .{ .color = portraitColor });
    drawStat(pos, style.hp, member.displayHp, member.maxHp, ko);
    drawStat(pos, style.mp, member.mp, member.maxMp, ko);
}

fn drawStat(pos: zhu.Vector2, stat: StatStyle, current: i32, max: i32, ko: bool) void {
    var style = layout.party.stat;
    var color = stat.color;
    if (ko) {
        // 文字阴影会跟随正文的透明度。
        style.title.option.color = style.title.option.color.scaleAlpha(koOpacity);
        style.value.option.color = style.value.option.color.scaleAlpha(koOpacity);
        const paint = &style.bar.paint;
        paint.background = paint.background.?.scaleAlpha(koOpacity);
        paint.border.?.color = paint.border.?.color.scaleAlpha(koOpacity);
        color = color.scaleAlpha(koOpacity);
    }
    const origin = pos.add(stat.position);
    style.title.drawI18n(stat.label, origin);
    style.value.drawFmt("{d}/{d}", .{ current, max }, origin);

    const bar = style.bar;
    bar.draw(origin);
    var fill = bar.rect(origin).pad(.all(bar.paint.border.?.width));
    const ratio = @as(f32, @floatFromInt(current)) / @as(f32, @floatFromInt(max));
    fill.size.x *= @round(ratio * 100) / 100;
    zhu.batch.drawShape(fill, .{ .color = color });
}

var continueButton: widget.Button = undefined;

fn updateContinue(origin: zhu.Vector2) bool {
    continueButton.selected = zhu.input.lastDevice == .keyboard or
        zhu.input.lastDevice == .gamepad;
    return continueButton.update(origin, .{});
}

fn drawResult(panel: zhu.Rect, title: widget.Label, card: zhu.Rect) void {
    layout.overlay.draw(.zero);
    layout.panel.paint.draw(.{ .rect = panel }, null);
    title.draw(panel.min);
    layout.party.card.paint.draw(.{ .rect = card }, null);
}

pub const defeat = struct {
    const view = layout.defeat;
    const buttonOrigin = view.panel.min.add(view.button);

    pub fn begin() void {
        continueButton = layout.continueButton;
        continueButton.label = .{ .name = .@"battle.defeat.continue" };
    }

    pub fn update() bool {
        return updateContinue(buttonOrigin);
    }

    pub fn draw() void {
        const card = view.card.offset(view.panel.min);
        drawResult(view.panel, view.title, card);
        for (view.messages) |message| message.draw(card.min);
        continueButton.draw(buttonOrigin);
    }
};

pub const victory = struct {
    const view = layout.victory;
    const intro = 0.65;
    const countTime = 0.9;
    pub var elapsed: f32 = 0;
    var phase: enum { intro, counting, ready } = undefined;
    var phaseTime: f32 = undefined;
    const buttonOrigin = view.panel.min.add(view.button);

    pub fn begin() void {
        elapsed = 0;
        phase = .intro;
        phaseTime = 0;
        continueButton = layout.continueButton;
        continueButton.disabled = true;
        continueButton.label = .{ .name = .@"common.confirm" };
    }

    pub fn update(delta: f32) bool {
        const dt = @min(delta, 0.25);
        elapsed += dt;
        if (phase == .ready) return updateContinue(buttonOrigin);

        const confirm = widget.Nav.triggered(.confirm, .press);
        phaseTime += dt;
        if (confirm or (phase == .counting and phaseTime >= countTime)) {
            phase = .ready;
            continueButton.disabled = false;
            continueButton.label = .{ .name = .@"battle.victory.continue" };
        } else if (phase == .intro and phaseTime >= intro) {
            phase = .counting;
            phaseTime = 0;
        }
        return false;
    }

    pub fn draw(world: *const World, rewards: *const State.Rewards) void {
        const card = view.card.offset(view.panel.min);
        drawResult(view.panel, view.title, card);
        const progress = switch (phase) {
            .intro => zhu.motion.Progress.init(0),
            .counting => zhu.motion.Progress.range(0, countTime, phaseTime)
                .ease(.smoothstep),
            .ready => zhu.motion.Progress.init(1),
        };
        drawAmount(.@"common.gold", rewards.gold, progress, card.min);
        drawAmount(.@"common.exp", rewards.exp, progress, card.min.addY(view.rowStep));

        var pos = card.min;
        var items: usize = 0;
        for (std.enums.values(ItemId)) |id| {
            const count = rewards.drops.get(id);
            if (count == 0) continue;
            const item = Item.get(id);
            zhu.batch.drawImageRect(zhu.image(item.icon), view.icon.offset(pos), .{});
            view.item.drawI18n(item.name, pos);
            view.count.drawFmt("x{d}", .{count}, pos);
            pos = pos.addY(view.itemStep);
            items += 1;
            if (items == 2) break;
        }
        if (items == 0) {
            if (phase == .ready) {
                view.empty.drawI18n(.@"battle.victory.no_drops", card.min);
            } else {
                view.empty.drawI18n(.@"battle.victory.resolving", card.min);
            }
        }

        pos = card.min;
        var levels: usize = 0;
        const members, const ids = world.slice(ActorId);
        for (members, ids) |entity, id| {
            const level = rewards.levelUps.get(id) orelse continue;
            const name = spawn.unitName(world, entity);
            view.member.drawNamed("{name} Lv.{level}", .{
                .name = zhu.text.styled(name, .{ .color = view.label.option.color }),
                .level = level.level,
            }, pos);
            var buf: [48]u8 = undefined;
            view.stats.drawText(level.stats(&buf), pos);
            pos = pos.addY(view.levelStep);
            levels += 1;
            if (levels == 2) break;
        }
        continueButton.draw(buttonOrigin);
    }

    fn drawAmount(
        name: zhu.i18n.Name,
        amount: u32,
        progress: zhu.motion.Progress,
        origin: zhu.Vector2,
    ) void {
        const total: f64 = @floatFromInt(amount);
        const value: u32 = @intFromFloat(@round(total * progress.t));
        view.label.drawI18n(name, origin);
        view.value.drawFmt("{d}", .{value}, origin);
    }
};
