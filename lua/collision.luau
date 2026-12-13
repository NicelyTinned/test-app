--!strict
-- Lightweight 2D collision queries. Rectangles use top-left x/y with positive w/h.

local Collision = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Circle = { x: number, y: number, r: number }

function Collision.point_rect(px: number, py: number, r: Rect): boolean
	return px >= r.x and py >= r.y and px <= r.x + r.w and py <= r.y + r.h
end

function Collision.rect_rect(a: Rect, b: Rect): boolean
	return a.x < b.x + b.w and a.x + a.w > b.x and a.y < b.y + b.h and a.y + a.h > b.y
end

function Collision.circle_circle(a: Circle, b: Circle): boolean
	local dx, dy = a.x - b.x, a.y - b.y
	local rr = a.r + b.r
	return dx * dx + dy * dy <= rr * rr
end

function Collision.circle_rect(c: Circle, r: Rect): boolean
	local x = math.max(r.x, math.min(c.x, r.x + r.w))
	local y = math.max(r.y, math.min(c.y, r.y + r.h))
	local dx, dy = c.x - x, c.y - y
	return dx * dx + dy * dy <= c.r * c.r
end

function Collision.point_circle(px: number, py: number, c: Circle): boolean
	local dx, dy = px - c.x, py - c.y
	return dx * dx + dy * dy <= c.r * c.r
end

function Collision.rect_contains(a: Rect, b: Rect): boolean
	return b.x >= a.x and b.y >= a.y and b.x + b.w <= a.x + a.w and b.y + b.h <= a.y + a.h
end

function Collision.rect_center(r: Rect): (number, number)
	return r.x + r.w * 0.5, r.y + r.h * 0.5
end

function Collision.rect_union(a: Rect, b: Rect): Rect
	local x, y = math.min(a.x, b.x), math.min(a.y, b.y)
	local right, bottom = math.max(a.x + a.w, b.x + b.w), math.max(a.y + a.h, b.y + b.h)
	return { x = x, y = y, w = right - x, h = bottom - y }
end

function Collision.rect_expand(r: Rect, amount: number): Rect
	return { x = r.x - amount, y = r.y - amount, w = r.w + amount * 2, h = r.h + amount * 2 }
end

-- Axis-separated movement against a dense array of solid Rect-like objects.
-- Mutates entity.x/y and returns (hit_x, hit_y, collider_x, collider_y).
function Collision.move_and_collide(entity: any, dx: number, dy: number, solids: { any }): (boolean, boolean, any?, any?)
	local hit_x, hit_y, collider_x, collider_y = false, false, nil, nil
	local w, h = entity.w or 0, entity.h or 0
	entity.x += dx
	if dx ~= 0 then
		for _, solid in solids do
			if solid ~= entity and solid.solid ~= false and Collision.rect_rect(entity, solid) then
				hit_x, collider_x = true, collider_x or solid
				if dx > 0 then entity.x = math.min(entity.x, solid.x - w)
				else entity.x = math.max(entity.x, solid.x + solid.w) end
			end
		end
	end
	entity.y += dy
	if dy ~= 0 then
		for _, solid in solids do
			if solid ~= entity and solid.solid ~= false and Collision.rect_rect(entity, solid) then
				hit_y, collider_y = true, collider_y or solid
				if dy > 0 then entity.y = math.min(entity.y, solid.y - h)
				else entity.y = math.max(entity.y, solid.y + solid.h) end
			end
		end
	end
	return hit_x, hit_y, collider_x, collider_y
end

return Collision
