--!strict
-- Grid tilemap backed by an existing Sheet. Tile indices exposed to Lua are 0-based;
-- nil means empty. This is a CPU-side map, not a native tilemap/GPU instancing API.

local Tilemap = {}
Tilemap.__index = Tilemap

export type Tilemap = typeof(setmetatable({} :: {
	sheet: any, cols: number, rows: number, cells: { number },
	x: number, y: number, visible: boolean,
}, Tilemap))

function Tilemap.new(sheet: any, cols: number, rows: number, x: number?, y: number?): Tilemap
	assert(cols > 0 and rows > 0 and cols % 1 == 0 and rows % 1 == 0, "tilemap dimensions must be positive integers")
	local cells = table.create(cols * rows, 0)
	return setmetatable({ sheet = sheet, cols = cols, rows = rows, cells = cells, x = x or 0, y = y or 0, visible = true }, Tilemap)
end

function Tilemap.in_bounds(self: Tilemap, x: number, y: number): boolean
	return x >= 1 and y >= 1 and x <= self.cols and y <= self.rows and x % 1 == 0 and y % 1 == 0
end

local function index(self: Tilemap, x: number, y: number): number
	return (y - 1) * self.cols + x
end

function Tilemap.set(self: Tilemap, x: number, y: number, tile: number?)
	assert(self:in_bounds(x, y), `tilemap.set: cell ({x}, {y}) is outside the map`)
	if tile == nil then
		self.cells[index(self, x, y)] = 0
	else
		assert(tile >= 0 and tile < self.sheet.count and tile % 1 == 0, "tile index must be a valid 0-based sheet frame")
		self.cells[index(self, x, y)] = tile + 1
	end
end

function Tilemap.get(self: Tilemap, x: number, y: number): number?
	if not self:in_bounds(x, y) then return nil end
	local tile = self.cells[index(self, x, y)]
	return if tile == 0 then nil else tile - 1
end

function Tilemap.fill(self: Tilemap, tile: number?)
	local value = if tile == nil then 0 else tile + 1
	if tile ~= nil then assert(tile >= 0 and tile < self.sheet.count and tile % 1 == 0, "invalid tile index") end
	for i = 1, #self.cells do self.cells[i] = value end
end

function Tilemap.clear(self: Tilemap)
	self:fill(nil)
end

function Tilemap.draw(self: Tilemap, x: number?, y: number?)
	if not self.visible then return end
	local ox, oy = self.x + (x or 0), self.y + (y or 0)
	local fw, fh = self.sheet.fw, self.sheet.fh
	local cells = self.cells
	for cy = 1, self.rows do
		local row = (cy - 1) * self.cols
		for cx = 1, self.cols do
			local tile = cells[row + cx]
			if tile ~= 0 then
				self.sheet:draw(tile - 1, ox + (cx - 1) * fw, oy + (cy - 1) * fh)
			end
		end
	end
end

function Tilemap.world_width(self: Tilemap): number return self.cols * self.sheet.fw end
function Tilemap.world_height(self: Tilemap): number return self.rows * self.sheet.fh end

function Tilemap.from_rows(sheet: any, rows: { { number? } }, x: number?, y: number?): Tilemap
	assert(#rows > 0 and #rows[1] > 0, "tilemap.from_rows: rows cannot be empty")
	local map = Tilemap.new(sheet, #rows[1], #rows, x, y)
	for cy, row in rows do
		assert(#row == map.cols, "tilemap.from_rows: all rows must have equal width")
		for cx, tile in row do
			if tile ~= nil then map:set(cx, cy, tile) end
		end
	end
	return map
end

return Tilemap
