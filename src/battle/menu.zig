const std = @import("std");
const zhu = @import("zhu");

const config = @import("../config.zig");
const resource = @import("../resource.zig");
const State = @import("State.zig");
const animation = @import("animation.zig");
const widget = zhu.extend.widget;

const ButtonGroup = widget.ButtonGroup;
const ActorId = resource.Party.ActorId;
const Item = config.Item;
const ItemId = Item.Id;

var playerPortrait: zhu.Image = undefined;
var monsterPortrait: zhu.Image = undefined;

const StatStyle = struct {
    position: zhu.Vector2,
    label: zhu.i18n.Name,
    color: zhu.Color,
};

const layout: struct {
    panel: widget.Panel,
    overlay: widget.Panel,
    backButton: widget.ClickButton,
    continueButton: widget.ClickButton,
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
    turnOrder: struct {
        position: zhu.Vector2,
        step: f32,
        frame: widget.Panel,
        actedTint: zhu.Color,
        koTint: zhu.Color,
        enemyBorder: zhu.Color,
        currentBorder: zhu.Color,
        currentOffset: zhu.Vector2,
        badge: widget.Panel,
        number: widget.Label,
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
    State.maxMonsters,
    resource.Party.maxSlots,
);

// 队伍指令 → 角色指令 → 技能或物品 → 目标。
var menuStack: [4]Menu = undefined;
var depth: usize = 0;
var backButton: widget.ClickButton = undefined;
var highlight: [maxCommands]f32 = undefined;
var focusTimer: zhu.Timer = .init(layout.party.focusDuration);

const Cursor = struct {
    command: ?usize = null,
    skill: ?usize = null,
    item: ?ItemId = null,
    target: ?struct { side: State.Side, index: usize } = null,
};

var cursorMemory: bool = undefined;
var cursors: std.EnumArray(ActorId, Cursor) = .initFill(.{});
var fightRound: ?u32 = null;

pub fn enter(player: zhu.Image, monster: zhu.Image, remember: bool) void {
    cursorMemory = remember;
    playerPortrait = player;
    monsterPortrait = monster;
    cursors = .initFill(.{});
    fightRound = null;
    log.count = 0;
}

pub fn beginTurn(state: *const State) void {
    depth = 0;
    const id = state.actingMemberId() orelse return;
    focusTimer.restart();
    if (fightRound != state.round) {
        partyMenu.buttons.reset();
        push(.party);
    } else {
        pushList(.actor, &actorMenu.buttons, cursors.get(id).command);
    }
}

pub fn showResult(state: *const State, result: ?State.Result) void {
    const action = result orelse {
        log.add(layout.log.damage, .@"battle.log.action_failed", .{});
        return;
    };
    depth = 0;
    log.record(state, action);
}

pub fn update(state: *const State, delta: f32) ?State.Action {
    focusTimer.update(delta);
    if (depth > 1 and backButton.update(panelOrigin)) {
        pop();
        return null;
    }
    var request: ?State.Action = null;
    switch (currentMenu()) {
        .party => return partyMenu.update(state, delta),
        .actor => request = actorMenu.update(state, delta),
        .target => request = targetMenu.update(state, delta),
        .skill => skillMenu.update(state, delta),
        .item => itemMenu.update(state, delta),
    }
    if (request != null) fightRound = state.round;
    return request;
}

pub fn draw(state: *const State) void {
    drawTurnOrder(state);
    drawTopStatus(state);
    log.draw();
    layout.panel.draw(.zero);
    const style = layout.party;
    const origin = panelOrigin.add(style.position);
    for (0..state.unitCount(.party)) |i| {
        const x = @as(f32, @floatFromInt(i)) * style.step;
        drawMember(state, i, origin.addX(x));
    }
    if (depth == 0) return;
    if (depth > 1) backButton.draw(panelOrigin);
    switch (currentMenu()) {
        .party => partyMenu.draw(),
        .actor => actorMenu.draw(),
        .target => targetMenu.draw(state),
        .skill => skillMenu.draw(state),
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
    if (!cursorMemory) return;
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
    // 战斗菜单四个方向都按顺序切换选项。
    const input = widget.Nav.read(.press);
    const nav: widget.Nav = .{
        .up = input.up or input.left,
        .down = input.down or input.right,
        .confirm = input.confirm,
    };
    return buttons.update(listOrigin, .{ .nav = nav }).clicked;
}

fn updateHighlight(buttons: *const ButtonGroup, delta: f32) void {
    const step = delta / layout.command.highlightDuration;
    for (0..buttons.itemCount()) |i| {
        const change = if (focused(buttons.buttonState(i))) step else -step;
        highlight[i] = std.math.clamp(highlight[i] + change, 0, 1);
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

    fn update(state: *const State, delta: f32) ?State.Action {
        const nav = widget.Nav.read(.press);
        const result = buttons.update(panelOrigin, .{ .nav = nav });
        updateHighlight(&buttons, delta);
        switch (result.to(Command) orelse return null) {
            .fight => {
                const id = state.actingMemberId().?;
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

    fn update(state: *const State, delta: f32) ?State.Action {
        const nav = widget.Nav.read(.press);
        const result = buttons.update(panelOrigin, .{ .nav = nav });
        updateHighlight(&buttons, delta);
        const command = result.to(Command) orelse return null;
        cursors.getPtr(state.actingMemberId().?).command = result.clicked;
        switch (command) {
            .attack => targetMenu.enter(state, .oneEnemy),
            .skill => skillMenu.enter(state),
            .item => itemMenu.enter(state),
            .guard => return .guard,
        }
        return null;
    }

    fn draw() void {
        drawButtons(&buttons);
    }
};

pub fn isTarget(side: State.Side, index: usize) bool {
    if (depth == 0 or currentMenu() != .target) return false;
    if (side != targetMenu.side) return false;
    const buttons = &targetMenu.buttons;
    const cursor = buttons.hovered() orelse buttons.selected orelse return false;
    return cursor == index;
}

const targetMenu = struct {
    var buttons = layout.listMenu.buttons;
    var side: State.Side = undefined;

    fn enter(state: *const State, scope: config.Scope) void {
        side = switch (scope) {
            .oneEnemy => .enemy,
            .oneAlly => .party,
        };
        const count = state.unitCount(side);
        buttons.grid.?.count = count;
        for (0..count) |i| buttons.setDisabled(i, state.hp(side, i) <= 0);

        const previous = cursors.get(state.actingMemberId().?).target;
        var selected: ?usize = null;
        if (previous) |target| {
            if (target.side == side) selected = target.index;
        }
        pushList(.target, &buttons, selected);
    }

    fn update(state: *const State, delta: f32) ?State.Action {
        const selected = select(&buttons);
        updateHighlight(&buttons, delta);
        const index = selected orelse return null;
        const actor = state.actingMemberId().?;
        const cursor = cursors.getPtr(actor);
        cursor.target = .{ .side = side, .index = index };
        switch (menuStack[depth - 2]) {
            .actor => return .{ .attack = index },
            .skill => {
                const id = config.Actor.get(actor).skills[cursor.skill.?];
                return .{ .skill = .{ .id = id, .target = index } };
            },
            .item => return .{ .item = .{ .id = cursor.item.?, .target = index } },
            else => unreachable,
        }
    }

    fn draw(state: *const State) void {
        for (0..buttons.itemCount()) |i| {
            const row = beginRow(&buttons, listOrigin, i, layout.command.listText);
            var buffer: [96]u8 = undefined;
            row.name.drawText(unitName(state, side, i, &buffer), row.origin);
            if (buttons.isDisabled(i)) {
                row.value.drawI18n(.@"battle.target.ko", row.origin);
            } else {
                const maxHp = switch (side) {
                    .enemy => state.enemyTroop.enemy().stats.mhp,
                    .party => blk: {
                        const id = state.party.activeMembers()[i];
                        break :blk state.party.status.get(id).stats.mhp;
                    },
                };
                const hp = state.hp(side, i);
                row.value.drawFmt("{d}/{d}", .{ hp, maxHp }, row.origin);
            }
        }
    }
};

const skillMenu = struct {
    var buttons = layout.listMenu.buttons;

    fn enter(state: *const State) void {
        const actor = state.actingMemberId().?;
        const mp = state.party.member(actor).mp;
        const skills = config.Actor.get(actor).skills;
        buttons.grid.?.count = skills.len;
        for (skills, 0..) |id, i| {
            buttons.setDisabled(i, mp < config.Skill.get(id).mpCost);
        }
        pushList(.skill, &buttons, cursors.get(actor).skill);
    }

    fn update(state: *const State, delta: f32) void {
        const selected = select(&buttons);
        updateHighlight(&buttons, delta);
        const index = selected orelse return;
        const id = state.actingMemberId().?;
        cursors.getPtr(id).skill = index;
        const actor = config.Actor.get(id);
        targetMenu.enter(state, config.Skill.get(actor.skills[index]).scope);
    }

    fn draw(state: *const State) void {
        const actor = state.actingMemberId().?;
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

    fn enter(state: *const State) void {
        const lastItem = cursors.get(state.actingMemberId().?).item;
        var len: usize = 0;
        var selected: ?usize = null;
        for (std.enums.values(ItemId)) |id| {
            if (Item.get(id).battleUse == null) continue;
            const count = state.inventory.bag.count(id);
            if (count == 0) continue;
            if (id == lastItem) selected = len;
            items[len] = .init(id, @intCast(count));
            len += 1;
        }
        buttons.grid.?.count = len;
        pushList(.item, &buttons, selected);
    }

    fn update(state: *const State, delta: f32) void {
        const selected = select(&buttons);
        updateHighlight(&buttons, delta);
        const index = selected orelse return;
        const id = items[index].item;
        cursors.getPtr(state.actingMemberId().?).item = id;
        targetMenu.enter(state, Item.get(id).battleUse.?.scope);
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

fn unitName(
    state: *const State,
    side: State.Side,
    index: usize,
    buffer: []u8,
) []const u8 {
    if (side == .party) {
        const id = state.party.activeMembers()[index];
        return state.avatar.memberName(id);
    }
    const name = zhu.i18n.get(state.enemyTroop.enemy().name);
    if (index == 0) return name;
    return zhu.format(buffer, "{s} {d}", .{ name, index + 1 });
}

fn drawTopStatus(state: *const State) void {
    const view = layout.topStatus;
    const origin = view.area.min;
    const old = zhu.batch.useScissor(view.area);
    defer _ = zhu.batch.useScissor(old);

    const next = animation.nextTurn();
    const outcome: State.Outcome = if (next) |value| value else state.outcome;
    if (outcome == .ongoing) {
        const index = if (next) |value| value.ongoing else state.currentTurn;
        const turn = state.order()[index];
        var buffer: [96]u8 = undefined;
        const name = unitName(state, turn.side, turn.index, &buffer);
        const side = zhu.i18n.get(switch (turn.side) {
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

    fn record(state: *const State, result: State.Result) void {
        const turn = state.order()[state.currentTurn];
        var actorBuffer: [96]u8 = undefined;
        const actor = unitName(state, turn.side, turn.index, &actorBuffer);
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

        const target = result.target.?;
        var targetBuffer: [96]u8 = undefined;
        const name = unitName(state, target.side, target.index, &targetBuffer);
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
            const guarded = target.side == .party and
                state.guarding.contains(state.party.activeMembers()[target.index]);
            var key: zhu.i18n.Name = .@"battle.log.damage";
            if (guarded) key = .@"battle.log.guarded_damage";
            add(style.damage, key, .{ .target = name, .amount = -target.hpChange });
        } else if (target.hpChange > 0) {
            add(style.recovery, .@"battle.log.recovery", .{
                .target = name,
                .amount = target.hpChange,
            });
        }
        if (state.hp(target.side, target.index) == 0) {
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

fn drawTurnOrder(state: *const State) void {
    const style = layout.turnOrder;
    var pos = style.position;
    const active = state.party.activeMembers();
    for (state.order(), 0..) |turn, i| {
        var frame = style.frame;
        const current = state.outcome == .ongoing and i == state.currentTurn;
        const origin = if (current) pos.add(style.currentOffset) else pos;
        var tint: zhu.Color = .white;
        if (animation.hp(state, turn.side, turn.index) <= 0) {
            tint = style.koTint;
        } else if (state.outcome == .ongoing and i < state.currentTurn) {
            tint = style.actedTint;
        } else if (current) {
            frame.paint.border.?.color = style.currentBorder;
        } else if (turn.side == .enemy) {
            frame.paint.border.?.color = style.enemyBorder;
        }
        frame.draw(origin);
        const rect = zhu.Rect.init(origin.add(frame.position), frame.size);
        const portrait = rect.pad(.all(frame.paint.border.?.width));
        const image = switch (turn.side) {
            .party => memberPortrait(active[turn.index]),
            .enemy => monsterPortrait,
        };
        zhu.batch.drawImageRect(image, portrait, .{ .color = tint });
        if (turn.side == .enemy) {
            const badge = style.badge;
            badge.draw(origin);
            const center = origin.add(badge.position).add(badge.size.scale(0.5));
            style.number.drawFmt("{d}", .{turn.index + 1}, center);
        }
        pos = pos.addX(style.step);
    }
}

const koOpacity = 0.5;

fn drawMember(state: *const State, index: usize, base: zhu.Vector2) void {
    const id = state.party.activeMembers()[index];
    const style = layout.party;
    const member = state.party.member(id);
    const hp = animation.hp(state, .party, index);
    const ko = hp <= 0;
    var pos = base;
    var card = style.card;
    var name = style.name;
    var portraitColor: zhu.Color = .white;
    if (ko) {
        card.paint.color = card.paint.color.scaleAlpha(koOpacity);
        name.color = zhu.Color.rgb(102, 102, 102).scaleAlpha(koOpacity);
        portraitColor = portraitColor.scaleAlpha(koOpacity);
    } else if (state.actingMemberId() == id) {
        const progress = focusTimer.ease(.cubeOut);
        pos = pos.add(style.currentOffset.scale(progress));
        var border = style.currentBorder;
        name.color = border.color;
        const pulse = zhu.ease.smoothstep(zhu.time.pingPong(style.pulsePeriod));
        border.color = border.color.mix(style.pulseColor, pulse).scaleAlpha(progress);
        card.paint.border = border;
    }
    card.draw(pos);
    const rect = style.nameRect.offset(pos);
    _ = zhu.text.drawIn(state.avatar.memberName(id), rect, name);

    const portrait = style.portrait.offset(pos);
    zhu.batch.drawImageRect(memberPortrait(id), portrait, .{ .color = portraitColor });
    const stats = state.party.status.get(id).stats;
    drawStat(pos, style.hp, hp, stats.mhp, ko);
    drawStat(pos, style.mp, member.mp, stats.mmp, ko);
}

// 与背包一样缩放完整头像，保留高帽和发饰。
fn memberPortrait(id: ActorId) zhu.Image {
    const image = config.Actor.get(id).portrait orelse return playerPortrait;
    return zhu.image(image);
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
    const rect = zhu.Rect.init(origin.add(bar.position), bar.size);
    var fill = rect.pad(.all(bar.paint.border.?.width));
    const ratio = @as(f32, @floatFromInt(current)) / @as(f32, @floatFromInt(max));
    fill.size.x *= @round(ratio * 100) / 100;
    zhu.batch.drawShape(fill, .{ .color = color });
}

var continueButton: widget.ClickButton = undefined;

fn updateContinue(origin: zhu.Vector2) bool {
    continueButton.selected = zhu.input.lastDevice == .keyboard or
        zhu.input.lastDevice == .gamepad;
    return continueButton.update(origin) or widget.Nav.read(.press).confirm;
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

        const confirm = widget.Nav.read(.press).confirm;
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

    pub fn draw(state: *const State, rewards: *const State.Rewards) void {
        const card = view.card.offset(view.panel.min);
        drawResult(view.panel, view.title, card);
        const progress = switch (phase) {
            .intro => zhu.Progress.init(0),
            .counting => zhu.Progress.range(0, countTime, phaseTime).ease(.smoothstep),
            .ready => zhu.Progress.init(1),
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
        for (state.party.activeMembers()) |id| {
            const level = rewards.levelUp(state.party, id) orelse continue;
            const name = state.avatar.memberName(id);
            zhu.text.drawNamed("{name} Lv.{level}", .{
                .name = zhu.text.styled(name, .{ .color = view.label.option.color }),
                .level = level.level,
            }, pos.add(view.member.position), view.member.option);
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
        progress: zhu.Progress,
        origin: zhu.Vector2,
    ) void {
        const total: f64 = @floatFromInt(amount);
        const value: u32 = @intFromFloat(@round(total * progress.t));
        view.label.drawI18n(name, origin);
        view.value.drawFmt("{d}", .{value}, origin);
    }
};
