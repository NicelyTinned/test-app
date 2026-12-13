--!strict
-- Small debug HUD using existing time/gfx stats. Call from a screen-space draw callback.

local Debug = {}

function Debug.overlay(x: number?, y: number?, color: number?)
	local px, py, c = x or 8, y or 8, color or 0xffffffff
	local fps = time.fps()
	local now = time.now()
	local frame = time.frame()
	local instances, batches, culled = gfx.stats()
	local lines = {
		`FPS: {math.floor(fps + 0.5)}`,
		`DT: {math.floor(time.delta() * 10000 + 0.5) / 10} ms`,
		`Frame: {frame}  Time: {string.format("%.2f", now)}s`,
		`Instances: {instances}  Batches: {batches}  Culled: {culled}`,
	}
	local width = 0
	for _, line in lines do width = math.max(width, gfx.measure(line, 13)) end
	gfx.rrect(px - 4, py - 4, width + 12, #lines * 17 + 8, 5, 0x10131ddd)
	for i, line in lines do gfx.text(line, px, py + (i - 1) * 17, 13, c) end
end

function Debug.log_stats()
	local instances, batches, culled = gfx.stats()
	log.info("fps", time.fps(), "frame", time.frame(), "instances", instances, "batches", batches, "culled", culled)
end

return Debug
