--!strict
-- Lua-side asset cache. The native API has no texture-destroy function, so clear()
-- only drops wrapper references; GPU resource reclamation remains engine-owned.

local Sheet = require("@engine/sheet")

local Assets = {}
Assets.__index = Assets

export type Assets = typeof(setmetatable({} :: { _images: { [string]: number }, _sheets: { [string]: any } }, Assets))

function Assets.new(): Assets
	return setmetatable({ _images = {}, _sheets = {} }, Assets)
end

local function key(path: string, filter: string?): string
	return path .. "\0" .. (filter or "linear")
end

function Assets.image(self: Assets, path: string, filter: string?): number
	local k = key(path, filter)
	local cached = self._images[k]
	if cached ~= nil then return cached end
	local texture = gfx.image(path, filter)
	self._images[k] = texture
	return texture
end

function Assets.sheet(self: Assets, path: string, frame_w: number, frame_h: number, filter: string?): any
	local k = key(path, filter) .. `\0{frame_w}x{frame_h}`
	local cached = self._sheets[k]
	if cached ~= nil then return cached end
	local texture = self:image(path, filter)
	local sheet = Sheet.new(texture, frame_w, frame_h)
	self._sheets[k] = sheet
	return sheet
end

function Assets.clear(self: Assets)
	table.clear(self._images)
	table.clear(self._sheets)
end

function Assets.count(self: Assets): (number, number)
	local images, sheets = 0, 0
	for _ in self._images do images += 1 end
	for _ in self._sheets do sheets += 1 end
	return images, sheets
end

return Assets
