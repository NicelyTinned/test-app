--!strict
-- Full-screen / full-canvas post-processing with custom GPU shaders.
--
--   local fx = PostFX.new(320, 180)           -- an offscreen canvas
--   function game.draw()
--       fx:begin(0x000000ff)                  -- everything now draws into the canvas
--       ... draw your world ...
--       fx:finish("scanlines", { strength = 0.4 }, 0, 0, W, H)   -- back to the screen, with an effect
--   end
--
-- Built-in effects (parameters in braces, defaults after `=`):
--   grayscale {amount=1}   invert {amount=1}   sepia {amount=1}
--   tint {r,g,b,amount=0.5}   vignette {strength=0.6}
--   scanlines {strength=0.3, count=180}        pixelate {x=64, y=36}
--   wave {amplitude=0.01, frequency=30, speed=4}
-- `pixelate` and `wave` resample the texture, so draw the whole canvas (the default).
-- Chain effects with a second PostFX: draw the first with `blit` into the second.

local PostFX = {}
PostFX.__index = PostFX

type Effect = { source: string, apply: (p: { [string]: number }) -> () }

local HEADER = "fn luma(c: vec3<f32>) -> f32 { return dot(c, vec3<f32>(0.299, 0.587, 0.114)); }\n"

local EFFECTS: { [string]: Effect } = {
	grayscale = {
		source = HEADER .. [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    return vec4<f32>(mix(c.rgb, vec3<f32>(luma(c.rgb)), params.v[0].x), c.a);
}]],
		apply = function(p)
			gfx.uniform(0, p.amount or 1)
		end,
	},
	invert = {
		source = [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    return vec4<f32>(mix(c.rgb, vec3<f32>(1.0) - c.rgb, params.v[0].x), c.a);
}]],
		apply = function(p)
			gfx.uniform(0, p.amount or 1)
		end,
	},
	sepia = {
		source = HEADER .. [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    let l = luma(c.rgb);
    let s = vec3<f32>(l * 1.07, l * 0.74, l * 0.43);
    return vec4<f32>(mix(c.rgb, s, params.v[0].x), c.a);
}]],
		apply = function(p)
			gfx.uniform(0, p.amount or 1)
		end,
	},
	tint = {
		source = [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    return vec4<f32>(mix(c.rgb, params.v[0].rgb, params.v[0].a), c.a);
}]],
		apply = function(p)
			gfx.uniform(0, p.r or 1, p.g or 0, p.b or 0, p.amount or 0.5)
		end,
	},
	vignette = {
		source = [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    let d = length(f.local - vec2<f32>(0.5)) * 1.41421356;
    let k = 1.0 - params.v[0].x * smoothstep(0.4, 1.0, d);
    return vec4<f32>(c.rgb * k, c.a);
}]],
		apply = function(p)
			gfx.uniform(0, p.strength or 0.6)
		end,
	},
	scanlines = {
		source = [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    let k = 1.0 - params.v[0].x * (0.5 + 0.5 * sin(f.local.y * params.v[0].y * 6.28318530));
    return vec4<f32>(c.rgb * k, c.a);
}]],
		apply = function(p)
			gfx.uniform(0, p.strength or 0.3, p.count or 180)
		end,
	},
	pixelate = {
		source = [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    let cells = max(params.v[0].xy, vec2<f32>(1.0));
    let uv = (floor(f.local * cells) + vec2<f32>(0.5)) / cells;
    return textureSample(tex, samp, uv) * f.color;
}]],
		apply = function(p)
			gfx.uniform(0, p.x or 64, p.y or 36)
		end,
	},
	wave = {
		source = [[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    let off = vec2<f32>(sin(f.uv.y * params.v[0].y + f.time * params.v[0].z) * params.v[0].x, 0.0);
    return textureSample(tex, samp, f.uv + off) * f.color;
}]],
		apply = function(p)
			gfx.uniform(0, p.amplitude or 0.01, p.frequency or 30, p.speed or 4)
		end,
	},
}

local compiled: { [string]: number } = {}

local function shader_for(name: string): (number, Effect)
	local effect = EFFECTS[name]
	if not effect then
		local names = {}
		for k in EFFECTS do
			names[#names + 1] = k
		end
		table.sort(names)
		error(`unknown post effect '{name}' (available: {table.concat(names, ", ")})`, 3)
	end
	local id = compiled[name]
	if not id then
		id = gfx.shader(effect.source)
		compiled[name] = id
	end
	return id, effect
end

PostFX.effects = EFFECTS

export type PostFX = typeof(setmetatable({} :: { canvas: number, w: number, h: number }, PostFX))

function PostFX.new(w: number, h: number, filter: string?): PostFX
	local canvas = gfx.canvas(w, h, filter)
	return setmetatable({ canvas = canvas, w = w, h = h }, PostFX)
end

-- Start drawing into the canvas. `clear` is a colour, or nil to keep the contents.
function PostFX.begin(self: PostFX, clear: number?)
	gfx.target(self.canvas, clear)
end

-- Draw the canvas into the *current* target through `effect` (a name, or nil for none).
function PostFX.blit(self: PostFX, effect: string?, params: { [string]: number }?, x: number?, y: number?, w: number?, h: number?)
	if effect then
		local id, def = shader_for(effect)
		gfx.use_shader(id)
		def.apply(params or {})
	end
	gfx.sprite(self.canvas, x or 0, y or 0, w or self.w, h or self.h)
	if effect then
		gfx.use_shader()
	end
end

-- Return to the screen and draw the canvas through `effect`.
function PostFX.finish(self: PostFX, effect: string?, params: { [string]: number }?, x: number?, y: number?, w: number?, h: number?)
	gfx.target()
	self:blit(effect, params, x, y, w, h)
end

return PostFX
