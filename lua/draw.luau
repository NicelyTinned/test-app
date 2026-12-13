--!strict
-- Convenience drawing helpers built only from the existing gfx primitives.

local Draw = {}

function Draw.text_center(text: string, x: number, y: number, size: number?, color: number?)
	local w = gfx.measure(text, size or 16)
	gfx.text(text, x - w * 0.5, y, size, color)
end

function Draw.text_right(text: string, x: number, y: number, size: number?, color: number?)
	local w = gfx.measure(text, size or 16)
	gfx.text(text, x - w, y, size, color)
end

function Draw.outline_rect(x: number, y: number, w: number, h: number, color: number?, thickness: number?)
	local c, t = color or 0xffffffff, thickness or 1
	gfx.line(x, y, x + w, y, t, c)
	gfx.line(x + w, y, x + w, y + h, t, c)
	gfx.line(x + w, y + h, x, y + h, t, c)
	gfx.line(x, y + h, x, y, t, c)
end

function Draw.bar(x: number, y: number, w: number, h: number, value: number, max_value: number, background: number?, foreground: number?)
	local ratio = if max_value <= 0 then 0 else math.max(0, math.min(1, value / max_value))
	gfx.rect(x, y, w, h, background or 0x202030ff)
	if ratio > 0 then gfx.rect(x, y, w * ratio, h, foreground or 0x50dc80ff) end
end

function Draw.triangle(x1: number, y1: number, x2: number, y2: number, x3: number, y3: number, color: number?, thickness: number?)
	local c, t = color or 0xffffffff, thickness or 1
	gfx.line(x1, y1, x2, y2, t, c)
	gfx.line(x2, y2, x3, y3, t, c)
	gfx.line(x3, y3, x1, y1, t, c)
end

function Draw.polygon(points: { { x: number, y: number } }, color: number?, thickness: number?)
	assert(#points >= 3, "polygon requires at least three points")
	local c, t = color or 0xffffffff, thickness or 1
	for i = 1, #points do
		local a, b = points[i], points[if i == #points then 1 else i + 1]
		gfx.line(a.x, a.y, b.x, b.y, t, c)
	end
end

function Draw.grid(x: number, y: number, cols: number, rows: number, cell_w: number, cell_h: number, color: number?, thickness: number?)
	local c, t = color or 0x404050ff, thickness or 1
	for col = 0, cols do
		local px = x + col * cell_w
		gfx.line(px, y, px, y + rows * cell_h, t, c)
	end
	for row = 0, rows do
		local py = y + row * cell_h
		gfx.line(x, py, x + cols * cell_w, py, t, c)
	end
end

return Draw
