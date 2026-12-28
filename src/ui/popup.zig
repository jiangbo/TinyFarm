const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const widget = zhu.extend.widget;
const OpenPopup = component.event.OpenPopup;
const Decision = enum(u16) { accept, decline };

const layout: struct {
    overlay: zhu.Color,
    panelPaint: widget.Paint,
    cardPaint: widget.Paint,
    lightButton: widget.Button.Style,
    quest: struct {
        size: zhu.Vector2,
        speaker: widget.Label,
        offer: widget.Label,
        card: zhu.Rect,
        title: widget.Label,
        description: widget.Label,
        objectiveTitle: widget.Label,
        objective: widget.Label,
        rewardTitle: widget.Label,
        reward: widget.Label,
        actions: [2]widget.Button,
    },
    recruit: struct {
        size: zhu.Vector2,
        speaker: widget.Label,
        card: zhu.Rect,
        portrait: zhu.Rect,
        name: widget.Label,
        line: widget.Label,
        actions: [2]widget.Button,
    },
    rest: struct {
        panel: zhu.Rect,
        title: widget.Label,
        hours: widget.Label,
        summary: widget.Label,
        card: zhu.Rect,
        row: struct {
            position: zhu.Vector2,
            height: f32,
            name: widget.Label,
            hp: f32,
            mp: f32,
            stat: zhu.text.Option,
            current: zhu.Color,
            after: zhu.Color,
        },
        buttons: widget.ButtonGroup,
    },
} = @import("popup.zon");

fn drawBackdrop(origin: zhu.Vector2, size: zhu.Vector2, card: zhu.Rect) void {
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = layout.overlay });
    layout.panelPaint.draw(.{ .rect = .init(origin, size) }, null);
    layout.cardPaint.draw(.{ .rect = card.offset(origin) }, null);
}

// 临时遭遇预览，正式战斗界面接入后移除。
pub const battle = struct {
    const Encounter = component.map.Encounter;
    const size = zhu.Vector2.xy(208, 112);
    var back: widget.ClickButton = undefined;

    pub fn open() void {
        back = .{
            .shape = .{ .rect = .init(.xy(48, 60), .xy(112, 32)) },
            .label = .{ .name = .@"common.back" },
            .style = layout.lightButton,
        };
    }

    pub fn update(world: *ecs.World) bool {
        const nav = widget.Nav.read(.press);
        const origin = zhu.camera.place(size, .center);
        if (!back.update(origin) and !nav.confirm and !nav.cancel) return false;

        const enemy = world.takeCurrent(Encounter).?;
        const encounter = world.getPtr(enemy, Encounter);
        encounter.cooldown = 1;
        const wander = world.getPtr(enemy, component.actor.Wander);
        world.getPtr(enemy, component.Position).* = wander.home;
        world.getPtr(enemy, component.motion.Velocity).value = .zero;
        world.getPtr(enemy, component.actor.Actor).action = .idle;
        wander.target = wander.home;
        wander.moving = false;
        wander.waitTimer = encounter.cooldown;
        wander.stuckTimer = 0;
        return true;
    }

    pub fn draw(name: zhu.i18n.Name) void {
        const origin = zhu.camera.place(size, .center);
        zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = layout.overlay });
        layout.panelPaint.draw(.{ .rect = .init(origin, size) }, null);
        zhu.text.drawI18n(name, origin.addXY(size.x / 2, 32), .{ .anchor = .center });
        back.draw(origin);
    }
};

const ActionButtons = struct {
    group: widget.ButtonGroup,
    offsets: [2]zhu.Tween(zhu.Vector2),
    colors: [2]zhu.Tween(zhu.Color),

    fn init(items: []const widget.Button) ActionButtons {
        var result: ActionButtons = .{
            .group = .{
                .selectOnHover = false,
                .showSelected = .navigation,
                .columns = 2,
                .hoverSound = .{ .name = .hover },
                .clickSound = .{ .name = .click },
                .styles = &.{layout.lightButton},
                .items = items,
            },
            .offsets = undefined,
            .colors = undefined,
        };
        for (items, 0..) |_, i| {
            const current = result.style(i);
            result.offsets[i] = .initAt(current.offset, 0.08, .cubeOut);
            result.colors[i] = .initAt(current.text.color, 0.08, .cubeOut);
        }
        return result;
    }

    fn style(self: *const ActionButtons, index: usize) widget.Button.StateStyle {
        const button = self.group.buttonStyle(index);
        return button.get(self.group.buttonState(index));
    }

    fn update(self: *ActionButtons, origin: zhu.Vector2, delta: f32) ?Decision {
        const nav = widget.Nav.read(.press).horizontal();
        if (self.group.updateEnum(Decision, origin, .{ .nav = nav })) |event| {
            return event;
        }
        for (self.group.items, 0..) |_, i| {
            const current = self.style(i);
            self.offsets[i].retarget(current.offset);
            self.colors[i].retarget(current.text.color);
            _ = self.offsets[i].update(delta);
            _ = self.colors[i].update(delta);
        }
        return null;
    }

    fn draw(self: *const ActionButtons, origin: zhu.Vector2) void {
        for (self.group.items, 0..) |button, i| {
            var current = self.style(i);
            current.offset = self.offsets[i].value();
            current.text.color = self.colors[i].value();
            button.draw(origin, current);
        }
    }
};

pub const quest = struct {
    const view = layout.quest;

    var offer: OpenPopup.QuestOffer = undefined;
    var origin: zhu.Vector2 = undefined;
    var actions: ActionButtons = undefined;

    pub fn open(request: OpenPopup.QuestOffer) void {
        offer = request;
        origin = zhu.camera.place(view.size, .center);
        actions = .init(&view.actions);
    }

    pub fn update(world: *ecs.World, delta: f32) ?widget.Close {
        if (zhu.action.released(.cancel)) return .close;
        if (actions.update(origin, delta)) |event| {
            if (event == .accept) {
                _ = world.getResource(resource.Quest).accept(offer.id);
            }
            return .close;
        }
        return null;
    }

    pub fn draw() void {
        const current = config.Quest.get(offer.id);
        drawBackdrop(origin, view.size, view.card);
        view.speaker.drawI18n(offer.speaker, origin);
        // 教程的任务未配置单独的邀请语，使用任务说明。
        view.offer.drawI18n(current.description, origin);
        view.title.drawI18n(current.title, origin);
        view.description.drawI18n(current.description, origin);
        view.objectiveTitle.draw(origin);
        switch (current.objective) {
            .defeat => |target| {
                const enemy = zhu.i18n.get(config.Enemy.get(target.enemy).name);
                const key = .@"quest_offer.objective.defeat_enemy_count";
                const args = .{ .enemy = enemy, .count = target.count };
                view.objective.drawI18nNamed(key, args, origin);
            },
        }

        view.rewardTitle.draw(origin);
        drawRewards(current.reward);
        actions.draw(origin);
    }

    fn drawRewards(reward: config.Quest.Reward) void {
        var buffer: [256]u8 = undefined;
        var len: usize = 0;
        if (reward.gold > 0) {
            const args = .{ .amount = reward.gold };
            len = zhu.i18n.format(&buffer, .@"quest_offer.reward.gold", args).len;
        }
        for (reward.items) |stack| {
            if (len > 0) {
                @memcpy(buffer[len..][0..3], " / ");
                len += 3;
            }
            const name = zhu.i18n.get(config.Item.get(stack.item).name);
            const args = .{ .item = name, .count = stack.count };
            len += zhu.i18n.format(buffer[len..], .@"quest_offer.reward.item", args).len;
        }
        if (len == 0) return view.reward.drawI18n(.@"quest_offer.reward.none", origin);
        view.reward.drawText(buffer[0..len], origin);
    }
};

pub const recruit = struct {
    const view = layout.recruit;

    var offer: OpenPopup.RecruitOffer = undefined;
    var origin: zhu.Vector2 = undefined;
    var actions: ActionButtons = undefined;

    pub fn open(request: OpenPopup.RecruitOffer) void {
        offer = request;
        origin = zhu.camera.place(view.size, .center);
        actions = .init(&view.actions);
    }

    pub fn update(world: *ecs.World, delta: f32) ?widget.Close {
        if (zhu.action.released(.cancel)) return .close;
        if (actions.update(origin, delta)) |event| {
            if (event == .accept) accept(world);
            return .close;
        }
        return null;
    }

    fn accept(world: *ecs.World) void {
        const party = world.getResource(resource.Party);
        const actor = config.Actor.get(offer.actor);
        const name = zhu.i18n.get(actor.name);
        const notice = world.getResource(resource.Notice).normal();
        if (!party.recruit(offer.actor)) {
            notice.showI18n(.@"recruitment.already_in_party", .{ .actor = name });
            return;
        }

        notice.showI18n(.@"recruitment.joined_party", .{ .actor = name });
        removeRecruiter(world, offer.target);
    }

    fn removeRecruiter(world: *ecs.World, target: ecs.Entity) void {
        if (world.current(component.actor.Interact) == target) {
            world.clearCurrent(component.actor.Interact);
        }
        if (world.current(component.actor.Dialog) == target) {
            world.clearCurrent(component.actor.Dialog);
        }
        world.destroyEntity(target);
    }

    pub fn draw(world: *const ecs.World) void {
        const actor = config.Actor.get(offer.actor);
        const name = zhu.i18n.get(actor.name);
        drawBackdrop(origin, view.size, view.card);
        view.speaker.drawI18n(actor.name, origin);

        const portrait = view.portrait.offset(origin);
        if (actor.portrait) |image| {
            zhu.batch.drawImage(zhu.image(image), portrait.min, .{
                .size = portrait.size,
            });
        } else {
            const avatar = world.getResource(resource.Avatar);
            avatar.drawPortrait(portrait.min, portrait.size.x);
        }

        view.name.drawText(name, origin);
        view.line.drawI18nNamed(.@"recruit_offer.prompt", .{ .actor = name }, origin);
        actions.draw(origin);
    }
};

pub const rest = struct {
    const view = layout.rest;
    const MenuEvent = enum(u16) { minus, plus, ok, cancel };
    const Request = enum { close, sync };
    const Stat = struct { current: i32, after: i32, limit: i32 };

    var hours: u8 = undefined;
    var buttons = view.buttons;

    pub fn open() void {
        hours = 8;
        buttons = view.buttons;
    }

    pub fn update(world: *ecs.World) ?Request {
        if (zhu.action.released(.cancel)) return .close;
        const nav = widget.Nav.read(.press);
        const event = buttons.updateEnum(MenuEvent, view.panel.min, .{ .nav = nav });
        switch (event orelse return null) {
            .minus => hours -= 1,
            .plus => hours += 1,
            .ok => {
                world.addEvent(component.event.Rest{ .hours = hours });
                return .sync;
            },
            .cancel => return .close,
        }
        hours = std.math.clamp(hours, 1, 24);
        return null;
    }

    pub fn draw(world: *const ecs.World) void {
        const origin = view.panel.min;
        drawBackdrop(origin, view.panel.size, view.card);
        view.title.draw(origin);
        view.hours.drawI18nNamed(.@"rest.hours", .{ .hours = hours }, origin);
        buttons.draw(origin);

        const party = world.getResource(resource.Party);
        const avatar = world.getResource(resource.Avatar);
        var pos = origin.add(view.row.position);
        var anyGain = false;
        for (party.activeMembers()) |id| {
            const current = party.member(id);
            const after = party.previewRest(id, hours);
            const stats = party.status.get(id).stats;
            if (after.hp > current.hp or after.mp > current.mp) anyGain = true;

            view.row.name.drawText(avatar.memberName(id), pos);
            const hp = pos.addXY(view.row.hp, 0);
            const mp = pos.addXY(view.row.mp, 0);
            drawStat(hp, .@"common.hp", .{
                .current = current.hp,
                .after = after.hp,
                .limit = stats.mhp,
            });
            drawStat(mp, .@"common.mp", .{
                .current = current.mp,
                .after = after.mp,
                .limit = stats.mmp,
            });
            pos.y += view.row.height;
        }

        const percent = resource.Party.restPercent(hours);
        if (!anyGain) {
            view.summary.drawI18n(.@"rest.summary.already_rested", origin);
        } else if (percent == 100) {
            view.summary.drawI18n(.@"rest.summary.full_recovery", origin);
        } else {
            const args = .{ .percent = percent };
            view.summary.drawI18nNamed(.@"rest.summary.recovery_percent", args, origin);
        }
    }

    fn drawStat(pos: zhu.Vector2, label: zhu.i18n.Name, stat: Stat) void {
        const option = view.row.stat;
        zhu.text.drawI18n(label, pos, option);
        var buffer: [24]u8 = undefined;
        const text = zhu.format(&buffer, "{d}/{d}", .{ stat.current, stat.limit });
        const value = pos.addXY(16, 0);
        zhu.text.draw(text, value, option.with(.color, view.row.current));
        if (stat.after == stat.current) return;

        const arrow = value.addXY(zhu.text.measure(text, option).x + 9, 0);
        const tint = view.summary.option.color;
        zhu.text.draw(">", arrow, option.with(.color, tint).with(.anchor, .center));
        const gain = option.with(.color, view.row.after);
        const result = arrow.addXY(9, 0);
        zhu.text.drawFmt("{d}/{d}", .{ stat.after, stat.limit }, result, gain);
    }
};
