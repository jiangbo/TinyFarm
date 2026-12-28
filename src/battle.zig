const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const config = @import("config.zig");
const resource = @import("resource.zig");

const widget = zhu.extend.widget;
const Encounter = component.map.Encounter;
const Actor = component.actor.Actor;
const scale = 2;
const spriteSize = zhu.Vector2.all(32 * scale);
const Side = enum { enemy, party };

const Sprite = struct {
    idle: zhu.Animation,
    animator: zhu.Animator,
    offset: zhu.Vector2,
    row: u8,
    flip: bool,
    shadowOffset: zhu.Vector2 = .zero,

    fn init(actor: Actor, idle: zhu.Animation, offset: zhu.Vector2) Sprite {
        return .{
            .idle = idle,
            .animator = idle.animator(),
            .offset = offset.scale(scale),
            .row = actor.frameRow(),
            .flip = actor.flip(),
        };
    }

    fn member(id: resource.Party.ActorId) Sprite {
        const npc = switch (id) {
            .player => {
                const player = config.player;
                const actor: Actor = .{ .facing = .left, .rows = player.rows };
                return Sprite.init(actor, player.animations.idle.?, player.offset);
            },
            .lyria => config.characters.lyria,
            .tori => config.characters.tori,
        };
        const actor: Actor = .{ .facing = .left, .rows = npc.rows };
        return Sprite.init(actor, npc.animations.idle.?, npc.offset);
    }

    fn draw(self: *const Sprite, position: zhu.Vector2) void {
        const origin = position.add(self.offset);

        // 阴影以图片底边为基准，配置偏移使用屏幕像素。
        const foot = zhu.Vector2.xy(position.x, origin.y + spriteSize.y - 15);
        const shadowCenter = foot.add(self.shadowOffset);
        zhu.batch.drawImage(zhu.batch.getCircleImage(), shadowCenter, .{
            .anchor = .center,
            .size = .xy(32, 12),
            .color = .rgba(8, 13, 20, 102),
        });

        // 主角的动画只提供帧号，各外观图层由 Avatar 取图。
        const frame = self.animator.frameIndex();
        if (self.idle.image(self.row, frame)) |image| {
            zhu.batch.drawImage(image, origin, .{
                .size = spriteSize,
                .flip = .{ .x = self.flip },
            });
        } else {
            avatar.draw(origin, .{
                .pose = .{ .row = self.row },
                .frame = frame,
                .size = spriteSize,
            });
        }
    }
};

const Turn = struct {
    side: Side,
    index: usize,
    agi: i32,

    fn faster(_: void, a: Turn, b: Turn) bool {
        return a.agi > b.agi;
    }
};

const maxMonsters = blk: {
    var count: usize = 0;
    for (std.enums.values(config.Troop)) |troop| count = @max(count, troop.count());
    break :blk count;
};

const Member = struct {
    id: resource.Party.ActorId,
    sprite: Sprite,
    hp: i32,
    maxHp: i32,
    mp: i32,
    maxMp: i32,
};

var clearColor: zhu.Color = undefined;
var ground: zhu.Image = undefined;
var backdrop: zhu.Image = undefined;
var monster: Sprite = undefined;
var monsterPortrait: zhu.Image = undefined;
var turnOrder: [resource.Party.maxSlots + maxMonsters]Turn = undefined;
var currentTurn: usize = undefined;
var monsterCount: usize = undefined;
var avatar: resource.Avatar = undefined;
var members: [resource.Party.maxSlots]Member = undefined;
var memberCount: usize = undefined;

const StatStyle = struct {
    position: zhu.Vector2,
    label: zhu.i18n.Name,
    color: zhu.Color,
};

const Command = enum(u16) { fight, escape, attack, skill, guard, item, selectEntry };

const layout: struct {
    panel: widget.Panel,
    turnOrder: struct {
        position: zhu.Vector2,
        step: f32,
        frame: widget.Panel,
        enemyBorder: zhu.Color,
        currentBorder: zhu.Color,
        currentOffset: zhu.Vector2,
        badge: widget.Panel,
        number: widget.Label,
    },
    party: struct {
        position: zhu.Vector2,
        step: f32,
        card: widget.Panel,
        nameRect: zhu.Rect,
        name: widget.Label,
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
        repeat: zhu.input.Repeat,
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
    partyMenu: widget.ButtonGroup,
    actorMenu: widget.ButtonGroup,
    listMenu: struct {
        noSkills: zhu.i18n.Name,
        noItems: zhu.i18n.Name,
        buttons: widget.ButtonGroup,
        empty: widget.Label,
    },
} = @import("zon/battle.zon");

const panelOrigin = layout.panel.position;
const maxCommands = @max(
    layout.partyMenu.items.len,
    layout.actorMenu.items.len,
    layout.listMenu.buttons.items.len,
);
var partyMenu = layout.partyMenu;
var actorMenu = layout.actorMenu;
var skillMenu = layout.listMenu.buttons;
var itemMenu = layout.listMenu.buttons;
var battleItems: [layout.listMenu.buttons.items.len]config.Item.Stack = undefined;
var lastItem: ?config.Item.Id = null;
var lastSkillIndex: ?usize = null;
var commands: *widget.ButtonGroup = undefined;
var repeat: widget.Nav.Repeat = .{ .timer = layout.command.repeat };
var highlight: [maxCommands]f32 = undefined;

fn showCommands(next: *widget.ButtonGroup, selected: ?usize) void {
    commands = next;
    commands.reset();
    if (selected) |i| commands.selected = i;
    repeat.reset();
    highlight = @splat(0);
}

pub fn init() void {
    ground = zhu.assets.loadImage(.battleGround, .{});
    backdrop = zhu.assets.loadImage(.battleBackdrop, .{});
}

pub fn enter(world: *const ecs.World, enemy: ecs.Entity) void {
    clearColor = world.getResource(resource.Map).clearColor();
    showCommands(&partyMenu, null);
    lastSkillIndex = null;
    lastItem = null;

    // 当前敌群只含一种怪物，全组同步播放待机动画。
    // 在角色副本上调整动作和朝向，保留地图上的巡逻状态。
    const troop = world.get(enemy, Encounter).troop;
    monsterCount = troop.count();
    var actor = world.get(enemy, Actor);
    actor.action = .idle;
    actor.facing = .right;
    const offset = world.get(enemy, component.render.Sprite).offset;
    monster = Sprite.init(actor, actor.animation(), offset);
    const enemyConfig = troop.enemy();
    monster.shadowOffset = enemyConfig.visual.shadowOffset;
    actor.facing = .down;
    monsterPortrait = monster.idle.image(actor.frameRow(), 0).?;

    // 按入战时已确认的外观和参战顺序展示队伍。
    avatar = world.getResource(resource.Avatar).*;
    const party = world.getResource(resource.Party);
    const active = party.activeMembers();
    memberCount = active.len;
    for (active, 0..) |id, i| {
        const member = party.member(id);
        const stats = party.status.get(id).stats;
        members[i] = .{
            .id = id,
            .sprite = Sprite.member(id),
            .hp = member.hp,
            .maxHp = stats.mhp,
            .mp = member.mp,
            .maxMp = stats.mmp,
        };
        turnOrder[i] = .{ .side = .party, .index = i, .agi = @max(1, stats.agi) };
    }

    // 先填入队员再填入敌人，稳定排序使同敏捷单位保持入场顺序。
    for (0..monsterCount) |i| {
        turnOrder[memberCount + i] = .{
            .side = .enemy,
            .index = i,
            .agi = @max(1, enemyConfig.stats.agi),
        };
    }
    const order = turnOrder[0 .. memberCount + monsterCount];
    std.mem.sort(Turn, order, {}, Turn.faster);
    currentTurn = 0;
    for (order) |turn| {
        if (turn.side == .enemy or members[turn.index].hp > 0) break;
        currentTurn += 1;
    }
}

// 回合系统接入前，先由首位参战角色选择技能和物品。
fn actingMember() *const Member {
    return &members[0];
}

fn showSkills() void {
    const member = actingMember();
    const skills = config.Actor.get(member.id).skills;
    skillMenu.items = layout.listMenu.buttons.items[0..skills.len];
    for (skills, 0..) |id, i| {
        skillMenu.setDisabled(i, member.mp < config.Skill.get(id).mpCost);
    }
    showCommands(&skillMenu, lastSkillIndex);
}

fn showItems(inv: *const resource.Inventory) void {
    var len: usize = 0;
    var selected: ?usize = null;
    for (std.enums.values(config.Item.Id)) |id| {
        if (config.Item.get(id).battleUse == null) continue;
        const count = inv.bag.count(id);
        if (count == 0) continue;
        if (id == lastItem) selected = len;
        battleItems[len] = .init(id, @intCast(count));
        len += 1;
    }
    itemMenu.items = layout.listMenu.buttons.items[0..len];
    showCommands(&itemMenu, selected);
}

fn inList() bool {
    return commands == &skillMenu or commands == &itemMenu;
}

pub fn update(world: *ecs.World, delta: f32) bool {
    _ = monster.animator.update(delta);
    for (members[0..memberCount]) |*member| {
        _ = member.sprite.animator.update(delta);
    }

    const nav = repeat.read(delta);
    if (nav.cancel) {
        if (inList()) {
            showCommands(&actorMenu, actorMenu.selected);
        } else if (commands == &actorMenu) {
            showCommands(&partyMenu, null);
        }
        return false;
    }
    const event = commands.updateEnum(Command, panelOrigin, .{ .nav = nav });
    const step = delta / layout.command.highlightDuration;
    for (commands.items, 0..) |_, i| {
        const state = commands.buttonState(i);
        const change = if (commandFocused(state)) step else -step;
        highlight[i] = std.math.clamp(highlight[i] + change, 0, 1);
    }
    switch (event orelse return false) {
        .fight => showCommands(&actorMenu, null),
        .escape => return tryEscape(world),
        .skill => showSkills(),
        .item => showItems(world.getResource(resource.Inventory)),
        // 先记住已确认的选择，目标选择和行动结算随回合系统接入。
        .selectEntry => {
            if (commands == &itemMenu) {
                lastItem = battleItems[itemMenu.selected.?].item;
            } else {
                lastSkillIndex = skillMenu.selected;
            }
        },
        .attack, .guard => {},
    }
    return false;
}

fn escapeSucceeded() bool {
    const forceEscape = true; // 临时必定成功，接入回合推进时移除。
    if (forceEscape) return true;
    return zhu.random.intMost(u8, 1, 100) <= 50;
}

fn tryEscape(world: *ecs.World) bool {
    if (!escapeSucceeded()) return false;

    // 敌人归位后等待冷却结束再巡逻。
    const enemy = world.takeCurrent(Encounter).?;
    const encounter = world.getPtr(enemy, Encounter);
    encounter.cooldown = 1;
    const wander = world.getPtr(enemy, component.actor.Wander);
    world.getPtr(enemy, component.Position).* = wander.home;
    world.getPtr(enemy, component.motion.Velocity).value = .zero;
    world.getPtr(enemy, Actor).action = .idle;
    wander.target = wander.home;
    wander.moving = false;
    wander.waitTimer = encounter.cooldown;
    wander.stuckTimer = 0;
    return true;
}

pub fn draw() void {
    zhu.batch.beginDraw(clearColor, .{});
    _ = zhu.batch.useCamera(.window);

    drawLayer(ground, 1);
    drawLayer(backdrop, 0.4);

    for (0..monsterCount) |i| {
        monster.draw(formationPosition(.enemy, i, monsterCount));
    }
    for (members[0..memberCount], 0..) |*member, i| {
        member.sprite.draw(formationPosition(.party, i, memberCount));
    }

    drawHud();
}

fn drawHud() void {
    drawTurnOrder();
    layout.panel.draw(.zero);
    const origin = panelOrigin.add(layout.party.position);
    for (members[0..memberCount], 0..) |*member, i| {
        const x = @as(f32, @floatFromInt(i)) * layout.party.step;
        drawMember(member, origin.addX(x));
    }
    drawCommands();
}

fn drawTurnOrder() void {
    const style = layout.turnOrder;
    var pos = style.position;
    for (turnOrder[0 .. memberCount + monsterCount], 0..) |turn, i| {
        var frame = style.frame;
        const current = i == currentTurn;
        const origin = if (current) pos.add(style.currentOffset) else pos;
        if (current) {
            frame.paint.border.?.color = style.currentBorder;
        } else if (turn.side == .enemy) {
            frame.paint.border.?.color = style.enemyBorder;
        }
        frame.draw(origin);
        const rect = zhu.Rect.init(origin.add(frame.position), frame.size);
        const portrait = rect.pad(.all(frame.paint.border.?.width));
        switch (turn.side) {
            .party => drawPortrait(members[turn.index].id, portrait),
            .enemy => {
                zhu.batch.drawImageRect(monsterPortrait, portrait, .{});
                const badge = style.badge;
                badge.draw(origin);
                const center = origin.add(badge.position).add(badge.size.scale(0.5));
                style.number.drawFmt("{d}", .{turn.index + 1}, center);
            },
        }
        pos = pos.addX(style.step);
    }
}

fn commandFocused(state: widget.Button.State) bool {
    return state != .normal and state != .disabled;
}

fn drawCommands() void {
    const style = layout.command;
    const isList = inList();
    const list = layout.listMenu;
    if (isList and commands.items.len == 0) {
        const message = if (commands == &itemMenu) list.noItems else list.noSkills;
        return list.empty.drawI18n(message, panelOrigin);
    }
    const option = if (isList) style.listText else style.text;
    const gap = zhu.text.measure(">", option).x + style.cursorGap;
    for (commands.items, 0..) |button, i| {
        const rect = button.shape.rect.offset(panelOrigin);
        const progress = zhu.ease.cubeOut(highlight[i]);
        const padding = std.math.lerp(style.padding, style.selectedPadding, progress);
        const origin = rect.min.addX(padding);
        const pos = origin.addY(rect.size.y * 0.5);
        var color = option.color.mix(style.selected, progress);
        const state = commands.buttonState(i);
        if (state == .disabled) color = style.disabled;
        if (state == .pressed) color = style.pressed;
        if (commandFocused(state)) {
            const blink = zhu.time.pingPong(style.cursorPeriod);
            const alpha = std.math.lerp(1, style.cursorMinAlpha, blink);
            const cursor = style.cursor.withAlpha(alpha);
            zhu.text.draw(">", pos, option.with(.color, cursor));
        }
        const label = option.with(.color, color);
        const namePos = pos.addX(gap);
        if (!isList) {
            zhu.text.draw(button.label.toText(), namePos, label);
            continue;
        }

        var sublabel = style.sublabel;
        const tint = sublabel.option.color.mix(style.selected, progress);
        sublabel.option.color = if (state == .disabled) style.disabled else tint;
        if (commands == &itemMenu) {
            const stack = battleItems[i];
            zhu.text.drawI18n(config.Item.get(stack.item).name, namePos, label);
            sublabel.drawFmt("x{d}", .{stack.count}, origin);
        } else {
            const id = config.Actor.get(actingMember().id).skills[i];
            const skill = config.Skill.get(id);
            zhu.text.drawI18n(skill.name, namePos, label);
            if (state == .disabled) {
                sublabel.drawI18nNamed(.@"battle.skill.low_mp", .{
                    .cost = skill.mpCost,
                }, origin);
            } else {
                sublabel.drawFmt("MP {d}", .{skill.mpCost}, origin);
            }
        }
    }
}

fn drawMember(member: *const Member, pos: zhu.Vector2) void {
    const style = layout.party;
    style.card.draw(pos);
    {
        const rect = style.nameRect.offset(pos);
        const previous = zhu.batch.useScissor(rect);
        defer _ = zhu.batch.useScissor(previous);
        style.name.drawText(avatar.memberName(member.id), rect.center());
    }

    drawPortrait(member.id, style.portrait.offset(pos));
    drawStat(pos, style.hp, member.hp, member.maxHp);
    drawStat(pos, style.mp, member.mp, member.maxMp);
}

// 与背包一样缩放完整头像，保留高帽和发饰。
fn drawPortrait(id: resource.Party.ActorId, portrait: zhu.Rect) void {
    if (config.Actor.get(id).portrait) |image| {
        zhu.batch.drawImageRect(zhu.image(image), portrait, .{});
    } else avatar.drawPortrait(portrait.min, portrait.size.x);
}

fn drawStat(pos: zhu.Vector2, stat: StatStyle, current: i32, max: i32) void {
    const style = layout.party.stat;
    const origin = pos.add(stat.position);
    style.title.drawI18n(stat.label, origin);
    style.value.drawFmt("{d}/{d}", .{ current, max }, origin);

    const bar = style.bar;
    bar.draw(origin);
    const rect = zhu.Rect.init(origin.add(bar.position), bar.size);
    var fill = rect.pad(.all(bar.paint.border.?.width));
    const ratio = @as(f32, @floatFromInt(current)) / @as(f32, @floatFromInt(max));
    fill.size.x *= @round(ratio * 100) / 100;
    zhu.batch.drawShape(fill, .{ .color = stat.color });
}

fn formationPosition(side: Side, index: usize, count: usize) zhu.Vector2 {
    // 以队伍中点为原点，偶数人数时中心落在中间两人之间。
    // 两侧都从上往下排列，按索引绘制即可让下方角色遮住上方角色。
    const center = zhu.Vector2.xy(if (side == .party) 480 else 160, 172);
    const step: zhu.Vector2 = if (side == .party) .xy(18, 28) else .xy(-18, 30);
    const middle = @as(f32, @floatFromInt(count - 1)) * 0.5;
    const distance = @as(f32, @floatFromInt(index)) - middle;
    var position = center.add(step.scale(distance));
    position.y = std.math.clamp(position.y, 96, 226);
    return position;
}

fn drawLayer(image: zhu.Image, vertical: f32) void {
    const screen = zhu.camera.size();
    const ratio = image.size.div(screen);
    const crop = screen.scale(@min(ratio.x, ratio.y));
    const source = image.rect().place(crop, .xy(0.5, vertical));
    zhu.batch.drawImage(image.sub(source), .zero, .{ .size = screen });
}
