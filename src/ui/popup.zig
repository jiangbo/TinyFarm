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
    rest: widget.Menu,
} = @import("popup.zon");

fn drawBackdrop(origin: zhu.Vector2, size: zhu.Vector2, card: zhu.Rect) void {
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = layout.overlay });
    layout.panelPaint.draw(.{ .rect = .init(origin, size) }, null);
    layout.cardPaint.draw(.{ .rect = card.offset(origin) }, null);
}

const ActionButtons = struct {
    group: widget.ButtonGroup,
    offsets: [2]zhu.Tween(zhu.Vector2),
    colors: [2]zhu.Tween(zhu.Color),

    fn init(items: []const widget.Button) ActionButtons {
        var result: ActionButtons = .{
            .group = .{
                .selected = 0,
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
        const state = self.group.buttonState(index);
        if (state == .pressed) return button.pressed;
        if (zhu.input.lastDevice == .mouse) {
            return if (self.group.hovered() == index) button.hover else button.normal;
        }
        return if (state == .selected) button.hover else button.normal;
    }

    fn update(self: *ActionButtons, origin: zhu.Vector2, delta: f32) ?Decision {
        const nav: widget.ButtonGroup.Nav = .{
            .left = zhu.action.pressed(.left),
            .right = zhu.action.pressed(.right),
            .confirm = zhu.key.anyPressed(&.{ .ENTER, .SPACE, .PAD_SOUTH }),
        };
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

    pub fn update(world: *ecs.World, delta: f32) bool {
        if (zhu.action.released(.cancel)) return true;
        if (actions.update(origin, delta)) |event| {
            if (event == .accept) {
                _ = world.getResource(resource.Quest).accept(offer.id);
            }
            return true;
        }
        return false;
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

    pub fn update(world: *ecs.World, delta: f32) bool {
        if (zhu.action.released(.cancel)) return true;
        if (actions.update(origin, delta)) |event| {
            if (event == .accept) accept(world);
            return true;
        }
        return false;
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
    const MenuEvent = enum(u8) { minus, plus, ok, cancel };

    var hours: u8 = undefined;
    var menu: widget.Menu = layout.rest;

    pub fn init() void {
        menu.centerInWindow();
    }

    pub fn open() void {
        hours = 8;
    }

    pub fn update(world: *ecs.World) bool {
        switch (menu.updateEnum(MenuEvent, .{}) orelse return false) {
            .minus => hours -= 1,
            .plus => hours += 1,
            .ok => {
                world.addEvent(component.event.Rest{ .hours = hours });
                return true;
            },
            .cancel => return true,
        }
        hours = std.math.clamp(hours, 1, 24);
        return false;
    }

    pub fn draw() void {
        menu.draw();

        const position = menu.position.add(.xy(140, 82));
        zhu.text.drawI18nNamed(.@"rest.hours", .{ .hours = hours }, position, .{
            .anchor = .center,
        });
    }
};
