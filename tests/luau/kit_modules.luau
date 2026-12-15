-- Every gamekit module loads, and the convenience entry point exposes all of them.
local Kit = require("@engine")
local expected = {
	"Game", "World", "Scene", "Rooms", "Timers", "Tween", "Sheet", "Assets", "Camera", "Particles",
	"Tilemap", "InputMap", "Collision", "Vec2", "Color", "Mathx", "Draw", "UI", "Path", "StateMachine", "Debug",
}
for _, name in expected do
	assert(Kit[name] ~= nil, "missing " .. name)
end
for _, extra in { "json", "framebuffer", "postfx" } do
	assert(require("@engine/" .. extra) ~= nil, extra)
end
return {}
