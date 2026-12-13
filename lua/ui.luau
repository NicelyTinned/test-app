--!strict
-- Immediate-mode UI helpers. Pointer coordinates come from input.pointer()/pressed().
-- Draw UI with the camera reset (gfx.camera_reset()) so hit tests and draw positions
-- share screen-space coordinates. The native input API has pointer-down but no up event.

local Collision = require("@engine/collision")
local UI = {}

UI.style = {
	panel = 0x171923e8,
	button = 0x34394aff,
	button_hover = 0x4b5670ff,
	button_down = 0x657daaff,
	text = 0xffffffff,
	muted = 0xaeb6c8ff,
	accent = 0x55c8a0ff,
}

local function pointer_over(x: number, y: number, w: number, h: number): boolean
	for i = 1, input.pointer_count() do
		local px, py = input.pointer(i)
		if px ~= nil and Collision.point_rect(px, py, { x = x, y = y, w = w, h = h }) then return true end
	end
	return false
end

function UI.button(x: number, y: number, w: number, h: number, label: string, style: any?): (boolean, boolean)
	local s = style or {}
	local hovered = pointer_over(x, y, w, h)
	local px, py = input.pressed()
	local clicked = px ~= nil and Collision.point_rect(px, py, { x = x, y = y, w = w, h = h })
	local fill = if hovered then (s.hover or UI.style.button_hover) else (s.color or UI.style.button)
	if clicked then fill = s.down or UI.style.button_down end
	gfx.rrect(x, y, w, h, s.radius or 6, fill)
	local text_w = gfx.measure(label, s.size or 16)
	gfx.text(label, x + (w - text_w) * 0.5, y + (h - (s.size or 16)) * 0.5, s.size or 16, s.text or UI.style.text)
	return clicked == true, hovered
end

function UI.panel(x: number, y: number, w: number, h: number, color: number?)
	gfx.rrect(x, y, w, h, 8, color or UI.style.panel)
end

function UI.label(text: string, x: number, y: number, size: number?, color: number?)
	gfx.text(text, x, y, size or 16, color or UI.style.text)
end

function UI.progress(x: number, y: number, w: number, h: number, value: number, max_value: number, color: number?)
	local ratio = if max_value <= 0 then 0 else math.max(0, math.min(1, value / max_value))
	gfx.rrect(x, y, w, h, h * 0.5, 0x252a36ff)
	if ratio > 0 then gfx.rrect(x, y, w * ratio, h, h * 0.5, color or UI.style.accent) end
end

return UI
