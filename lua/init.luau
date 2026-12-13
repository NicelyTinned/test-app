--!strict
-- Convenience entry point. Every module can also be required individually.

return {
	Game = require("@engine/game"),
	World = require("@engine/world"),
	Scene = require("@engine/scene"),
	Rooms = require("@engine/rooms"),
	Timers = require("@engine/timer"),
	Tween = require("@engine/tween"),
	Sheet = require("@engine/sheet"),
	Assets = require("@engine/assets"),
	Camera = require("@engine/camera"),
	Particles = require("@engine/particles"),
	Tilemap = require("@engine/tilemap"),
	InputMap = require("@engine/input_map"),
	Collision = require("@engine/collision"),
	Vec2 = require("@engine/vec2"),
	Color = require("@engine/color"),
	Mathx = require("@engine/mathx"),
	Draw = require("@engine/draw"),
	UI = require("@engine/ui"),
	Path = require("@engine/path"),
	StateMachine = require("@engine/state_machine"),
	Debug = require("@engine/debug"),
}
