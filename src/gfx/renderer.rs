//! wgpu renderer: executes a recorded [`DrawList`].
//!
//! * One instanced draw per batch; pipelines are cached per
//!   (target format, blend mode, shader).
//! * Passes: the main surface plus any canvases the script drew into.
//! * Virtual resolution: the main pass renders into an internal target which a
//!   final blit scales into the window.
//!
//! The renderer is surface-agnostic: it draws into any `TextureView`, so the
//! same code serves the window, Android surfaces and headless screenshots.

use super::{
    draw::{Blend, DrawList, Instance, TARGET_MAIN},
    shaders::{self, Shaders},
};
use crate::{
    assets::{Assets, TexOp},
    display,
};
use std::{collections::HashMap, num::NonZeroU64};

const INITIAL_CAPACITY: usize = 4096;
const INSTANCE_SIZE: u64 = std::mem::size_of::<Instance>() as u64;
/// Canvases and the virtual target. Fixed so pipelines are shared.
const OFFSCREEN_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;
const GLOBALS_SIZE: u64 = 16;
const PARAMS_SIZE: u64 = 64;

struct GpuTexture {
    bind_group: wgpu::BindGroup,
    texture: wgpu::Texture,
    view: wgpu::TextureView,
}

/// A uniform buffer holding many fixed-size slots addressed by dynamic offset.
struct Slots {
    buffer: wgpu::Buffer,
    bind_group: wgpu::BindGroup,
    capacity: usize,
    stride: u64,
    binding_size: u64,
}

impl Slots {
    fn new(device: &wgpu::Device, layout: &wgpu::BindGroupLayout, stride: u64, binding_size: u64, capacity: usize) -> Self {
        let buffer = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("uniform slots"),
            size: stride * capacity as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("uniform slots bg"),
            layout,
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: wgpu::BindingResource::Buffer(wgpu::BufferBinding {
                    buffer: &buffer,
                    offset: 0,
                    size: NonZeroU64::new(binding_size),
                }),
            }],
        });
        Self { buffer, bind_group, capacity, stride, binding_size }
    }

    fn ensure(&mut self, device: &wgpu::Device, layout: &wgpu::BindGroupLayout, needed: usize) {
        if needed > self.capacity {
            *self = Self::new(device, layout, self.stride, self.binding_size, needed.next_power_of_two());
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
struct PipelineKey {
    format: wgpu::TextureFormat,
    blend: Blend,
    shader: u32,
}

struct VirtualTarget {
    _texture: wgpu::Texture,
    view: wgpu::TextureView,
    size: (u32, u32),
}

pub struct Renderer {
    device: wgpu::Device,
    queue: wgpu::Queue,

    builtin: wgpu::ShaderModule,
    custom_modules: HashMap<u32, Option<wgpu::ShaderModule>>,
    pipelines: HashMap<PipelineKey, Option<wgpu::RenderPipeline>>,
    layout_builtin: wgpu::PipelineLayout,
    layout_custom: wgpu::PipelineLayout,
    globals_layout: wgpu::BindGroupLayout,
    params_layout: wgpu::BindGroupLayout,
    tex_layout: wgpu::BindGroupLayout,

    globals: Slots,
    params: Slots,
    staging: Vec<u8>,

    nearest: wgpu::Sampler,
    linear: wgpu::Sampler,
    textures: Vec<Option<GpuTexture>>,

    instances: wgpu::Buffer,
    capacity: usize,

    virtual_target: Option<VirtualTarget>,
    blit_module: wgpu::ShaderModule,
    blit_layout: wgpu::BindGroupLayout,
    blit_pipeline_layout: wgpu::PipelineLayout,
    blit_pipelines: HashMap<wgpu::TextureFormat, wgpu::RenderPipeline>,
    blit_uniform: wgpu::Buffer,
}

fn blend_state(b: Blend) -> Option<wgpu::BlendState> {
    use wgpu::{BlendComponent as C, BlendFactor as F, BlendOperation::Add};
    match b {
        Blend::Alpha => Some(wgpu::BlendState::ALPHA_BLENDING),
        Blend::Add => Some(wgpu::BlendState {
            color: C { src_factor: F::SrcAlpha, dst_factor: F::One, operation: Add },
            alpha: C { src_factor: F::One, dst_factor: F::One, operation: Add },
        }),
        // result = src*dst + dst*(1 - src.a): alpha 1 multiplies, alpha 0 leaves dst alone.
        Blend::Multiply => Some(wgpu::BlendState {
            color: C { src_factor: F::Dst, dst_factor: F::OneMinusSrcAlpha, operation: Add },
            alpha: C { src_factor: F::Zero, dst_factor: F::One, operation: Add },
        }),
        Blend::Replace => None,
    }
}

fn align_up(v: u64, a: u64) -> u64 {
    v.div_ceil(a) * a
}

impl Renderer {
    pub fn new(device: wgpu::Device, queue: wgpu::Queue, _surface_format: wgpu::TextureFormat) -> Self {
        let builtin = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("tiny-engine builtin"),
            source: wgpu::ShaderSource::Wgsl(shaders::builtin_source().into()),
        });
        let blit_module = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("tiny-engine blit"),
            source: wgpu::ShaderSource::Wgsl(shaders::BLIT.into()),
        });

        let slot_layout = |label, vis, size: u64| {
            device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
                label: Some(label),
                entries: &[wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: vis,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Uniform,
                        has_dynamic_offset: true,
                        min_binding_size: NonZeroU64::new(size),
                    },
                    count: None,
                }],
            })
        };
        let globals_layout = slot_layout("globals layout", wgpu::ShaderStages::VERTEX_FRAGMENT, GLOBALS_SIZE);
        let params_layout = slot_layout("params layout", wgpu::ShaderStages::FRAGMENT, PARAMS_SIZE);
        let tex_entry = |binding, ty| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::FRAGMENT,
            ty,
            count: None,
        };
        let tex_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("texture layout"),
            entries: &[
                tex_entry(
                    0,
                    wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: true },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                ),
                tex_entry(1, wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering)),
            ],
        });

        let layout_builtin = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("builtin layout"),
            bind_group_layouts: &[Some(&globals_layout), Some(&tex_layout)],
            immediate_size: 0,
        });
        let layout_custom = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("custom layout"),
            bind_group_layouts: &[Some(&globals_layout), Some(&tex_layout), Some(&params_layout)],
            immediate_size: 0,
        });

        let align = device.limits().min_uniform_buffer_offset_alignment as u64;
        let globals = Slots::new(&device, &globals_layout, align_up(GLOBALS_SIZE, align), GLOBALS_SIZE, 8);
        let params = Slots::new(&device, &params_layout, align_up(PARAMS_SIZE, align), PARAMS_SIZE, 16);

        let mk_sampler = |filter| {
            device.create_sampler(&wgpu::SamplerDescriptor {
                address_mode_u: wgpu::AddressMode::ClampToEdge,
                address_mode_v: wgpu::AddressMode::ClampToEdge,
                mag_filter: filter,
                min_filter: filter,
                ..Default::default()
            })
        };
        let nearest = mk_sampler(wgpu::FilterMode::Nearest);
        let linear = mk_sampler(wgpu::FilterMode::Linear);

        let blit_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("blit layout"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::VERTEX,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Uniform,
                        has_dynamic_offset: false,
                        min_binding_size: NonZeroU64::new(32),
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: true },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 2,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering),
                    count: None,
                },
            ],
        });
        let blit_pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("blit pipeline layout"),
            bind_group_layouts: &[Some(&blit_layout)],
            immediate_size: 0,
        });
        let blit_uniform = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("blit uniform"),
            size: 32,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });

        let instances = Self::make_instance_buffer(&device, INITIAL_CAPACITY);
        Self {
            device,
            queue,
            builtin,
            custom_modules: HashMap::new(),
            pipelines: HashMap::new(),
            layout_builtin,
            layout_custom,
            globals_layout,
            params_layout,
            tex_layout,
            globals,
            params,
            staging: Vec::new(),
            nearest,
            linear,
            textures: Vec::new(),
            instances,
            capacity: INITIAL_CAPACITY,
            virtual_target: None,
            blit_module,
            blit_layout,
            blit_pipeline_layout,
            blit_pipelines: HashMap::new(),
            blit_uniform,
        }
    }

    fn make_instance_buffer(device: &wgpu::Device, capacity: usize) -> wgpu::Buffer {
        device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("instances"),
            size: capacity as u64 * INSTANCE_SIZE,
            usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        })
    }

    pub fn device(&self) -> &wgpu::Device {
        &self.device
    }

    /// Largest texture side this GPU accepts.
    pub fn max_texture_size(&self) -> u32 {
        self.device.limits().max_texture_dimension_2d
    }

    pub fn present(&self, frame: wgpu::SurfaceTexture) {
        self.queue.present(frame);
    }

    // ---- textures ------------------------------------------------------

    fn make_texture(&mut self, id: u32, w: u32, h: u32, nearest: bool, render_target: bool) -> wgpu::Texture {
        let mut usage = wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST;
        if render_target {
            usage |= wgpu::TextureUsages::RENDER_ATTACHMENT;
        }
        let texture = self.device.create_texture(&wgpu::TextureDescriptor {
            label: Some("game texture"),
            size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: OFFSCREEN_FORMAT,
            usage,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let view = texture.create_view(&Default::default());
        let sampler = if nearest { &self.nearest } else { &self.linear };
        let bind_group = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("texture bg"),
            layout: &self.tex_layout,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&view) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::Sampler(sampler) },
            ],
        });
        let idx = id as usize;
        if self.textures.len() <= idx {
            self.textures.resize_with(idx + 1, || None);
        }
        self.textures[idx] = Some(GpuTexture { bind_group, texture: texture.clone(), view });
        texture
    }

    fn write_pixels(&self, texture: &wgpu::Texture, x: u32, y: u32, w: u32, h: u32, bytes: &[u8]) {
        self.queue.write_texture(
            wgpu::TexelCopyTextureInfo {
                texture,
                mip_level: 0,
                origin: wgpu::Origin3d { x, y, z: 0 },
                aspect: wgpu::TextureAspect::All,
            },
            bytes,
            wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(4 * w), rows_per_image: Some(h) },
            wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
        );
    }

    /// Applies texture work queued by scripts since the last frame, in order.
    pub fn upload_pending(&mut self, assets: &mut Assets) {
        for op in assets.take_pending() {
            match op {
                TexOp::Upload { id, data } => {
                    let t = self.make_texture(id, data.width, data.height, data.nearest, false);
                    self.write_pixels(&t, 0, 0, data.width, data.height, &data.pixels);
                }
                TexOp::Create { id, width, height, nearest, render_target } => {
                    self.make_texture(id, width, height, nearest, render_target);
                }
                TexOp::Update { id, x, y, width, height, bytes } => {
                    if let Some(Some(t)) = self.textures.get(id as usize) {
                        self.write_pixels(&t.texture, x, y, width, height, &bytes);
                    }
                }
            }
        }
    }

    // ---- pipelines -----------------------------------------------------

    fn build_pipeline(
        device: &wgpu::Device,
        module: &wgpu::ShaderModule,
        layout: &wgpu::PipelineLayout,
        key: PipelineKey,
        fs_entry: &str,
    ) -> wgpu::RenderPipeline {
        const ATTRS: [wgpu::VertexAttribute; 7] = wgpu::vertex_attr_array![
            0 => Float32x2, 1 => Float32x2, 2 => Float32x4, 3 => Unorm8x4, 4 => Float32, 5 => Uint32, 6 => Float32
        ];
        device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("sprite pipeline"),
            layout: Some(layout),
            vertex: wgpu::VertexState {
                module,
                entry_point: Some("vs_main"),
                compilation_options: Default::default(),
                buffers: &[Some(wgpu::VertexBufferLayout {
                    array_stride: INSTANCE_SIZE,
                    step_mode: wgpu::VertexStepMode::Instance,
                    attributes: &ATTRS,
                })],
            },
            fragment: Some(wgpu::FragmentState {
                module,
                entry_point: Some(fs_entry),
                compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState {
                    format: key.format,
                    blend: blend_state(key.blend),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleStrip, ..Default::default() },
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            multiview_mask: None,
            cache: None,
        })
    }

    /// Builds (once) the pipeline for `key`. Custom shaders are compiled
    /// inside an error scope so a bad one only disables itself.
    fn ensure_pipeline(&mut self, key: PipelineKey, shaders: &Shaders) {
        if self.pipelines.contains_key(&key) {
            return;
        }
        let pipeline = if key.shader == 0 {
            Some(Self::build_pipeline(&self.device, &self.builtin, &self.layout_builtin, key, "fs_main"))
        } else {
            let guard = self.device.push_error_scope(wgpu::ErrorFilter::Validation);
            let module = self.custom_modules.entry(key.shader).or_insert_with(|| {
                shaders.full_source(key.shader).map(|src| {
                    self.device.create_shader_module(wgpu::ShaderModuleDescriptor {
                        label: Some("custom shader"),
                        source: wgpu::ShaderSource::Wgsl(src.into()),
                    })
                })
            });
            let built = module
                .as_ref()
                .map(|m| Self::build_pipeline(&self.device, m, &self.layout_custom, key, "fs_custom"));
            match pollster::block_on(guard.pop()) {
                None => built,
                Some(e) => {
                    log::error!("custom shader {} failed on the GPU and will be skipped: {e}", key.shader);
                    None
                }
            }
        };
        self.pipelines.insert(key, pipeline);
    }

    fn ensure_virtual(&mut self, w: u32, h: u32) {
        if self.virtual_target.as_ref().is_some_and(|v| v.size == (w, h)) {
            return;
        }
        let texture = self.device.create_texture(&wgpu::TextureDescriptor {
            label: Some("virtual target"),
            size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: OFFSCREEN_FORMAT,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let view = texture.create_view(&Default::default());
        self.virtual_target = Some(VirtualTarget { _texture: texture, view, size: (w, h) });
    }

    // ---- frame ---------------------------------------------------------

    /// Draws `list` into `target`. `target_px` is the target's size in pixels.
    pub fn render(
        &mut self,
        target: &wgpu::TextureView,
        target_format: wgpu::TextureFormat,
        target_px: (u32, u32),
        list: &DrawList,
        shaders: &Shaders,
    ) {
        let virt = list.present.virtual_size;
        if let Some((vw, vh)) = virt {
            self.ensure_virtual(vw, vh);
        }
        let main_format = if virt.is_some() { OFFSCREEN_FORMAT } else { target_format };

        // Pipelines first: encoding below only needs shared borrows.
        let pass_format = |pass_target: u32| if pass_target == TARGET_MAIN { main_format } else { OFFSCREEN_FORMAT };
        for (i, pass) in list.passes.iter().enumerate() {
            let end = list.passes.get(i + 1).map_or(list.batches.len(), |p| p.batch_start as usize);
            for b in &list.batches[pass.batch_start as usize..end] {
                let st = list.states[b.state as usize];
                self.ensure_pipeline(PipelineKey { format: pass_format(pass.target), blend: st.blend, shader: st.shader }, shaders);
            }
        }

        // Per-pass globals and per-state shader parameters.
        let align = self.globals.stride;
        self.globals.ensure(&self.device, &self.globals_layout, list.passes.len());
        self.staging.clear();
        self.staging.resize(list.passes.len() * align as usize, 0);
        let main_px = match virt {
            Some(v) => v,
            None => target_px,
        };
        let px_size = |pass: &super::draw::Pass| -> (u32, u32) {
            if pass.target == TARGET_MAIN {
                main_px
            } else {
                (pass.size[0] as u32, pass.size[1] as u32)
            }
        };
        for (i, pass) in list.passes.iter().enumerate() {
            let (pw, _) = px_size(pass);
            let scale = pw as f32 / pass.size[0];
            let data = [pass.size[0], pass.size[1], scale, list.time];
            let off = i * align as usize;
            self.staging[off..off + 16].copy_from_slice(bytemuck::cast_slice(&data));
        }
        self.queue.write_buffer(&self.globals.buffer, 0, &self.staging);

        let pstride = self.params.stride;
        self.params.ensure(&self.device, &self.params_layout, list.uniforms.len());
        self.staging.clear();
        self.staging.resize(list.uniforms.len() * pstride as usize, 0);
        for (i, u) in list.uniforms.iter().enumerate() {
            let off = i * pstride as usize;
            self.staging[off..off + 64].copy_from_slice(bytemuck::cast_slice(u));
        }
        self.queue.write_buffer(&self.params.buffer, 0, &self.staging);

        let n = list.instances.len();
        if n > self.capacity {
            self.capacity = n.next_power_of_two();
            self.instances = Self::make_instance_buffer(&self.device, self.capacity);
        }
        if n > 0 {
            self.queue.write_buffer(&self.instances, 0, bytemuck::cast_slice(&list.instances));
        }

        let mut encoder = self.device.create_command_encoder(&Default::default());
        for (i, pass) in list.passes.iter().enumerate() {
            let end = list.passes.get(i + 1).map_or(list.batches.len(), |p| p.batch_start as usize);
            let batches = &list.batches[pass.batch_start as usize..end];

            let (view, format) = if pass.target == TARGET_MAIN {
                (virt.and(self.virtual_target.as_ref().map(|v| &v.view)).unwrap_or(target), main_format)
            } else {
                match self.textures.get(pass.target as usize) {
                    Some(Some(t)) => (&t.view, OFFSCREEN_FORMAT),
                    _ => continue, // canvas not created yet: nothing to draw into
                }
            };
            let load = if i == 0 {
                let c = list.clear.to_be_bytes();
                wgpu::LoadOp::Clear(unpack_color(c))
            } else {
                match pass.clear {
                    Some(c) => wgpu::LoadOp::Clear(unpack_color(c.to_be_bytes())),
                    None => wgpu::LoadOp::Load,
                }
            };
            if batches.is_empty() && matches!(load, wgpu::LoadOp::Load) {
                continue;
            }

            let (pw, ph) = px_size(pass);
            let sx = pw as f32 / pass.size[0];
            let sy = ph as f32 / pass.size[1];
            let mut rp = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("pass"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations { load, store: wgpu::StoreOp::Store },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: None,
                occlusion_query_set: None,
                multiview_mask: None,
            });
            rp.set_bind_group(0, &self.globals.bind_group, &[(i as u64 * align) as u32]);

            let mut bound: Option<PipelineKey> = None;
            let mut scissored = false;
            for b in batches {
                let st = list.states[b.state as usize];
                let key = PipelineKey { format, blend: st.blend, shader: st.shader };
                let Some(Some(pipeline)) = self.pipelines.get(&key) else { continue };
                let Some(Some(tex)) = self.textures.get(b.tex as usize) else { continue };
                if b.tex == pass.target {
                    continue; // a canvas cannot be sampled while it is the target
                }
                if bound != Some(key) {
                    rp.set_pipeline(pipeline);
                    bound = Some(key);
                }
                match st.clip {
                    Some([cx, cy, cw, ch]) => {
                        let x0 = (cx * sx).floor().clamp(0.0, pw as f32);
                        let y0 = (cy * sy).floor().clamp(0.0, ph as f32);
                        let x1 = ((cx + cw) * sx).ceil().clamp(x0, pw as f32);
                        let y1 = ((cy + ch) * sy).ceil().clamp(y0, ph as f32);
                        rp.set_scissor_rect(x0 as u32, y0 as u32, (x1 - x0) as u32, (y1 - y0) as u32);
                        scissored = true;
                    }
                    None if scissored => {
                        rp.set_scissor_rect(0, 0, pw, ph);
                        scissored = false;
                    }
                    None => {}
                }
                rp.set_bind_group(1, &tex.bind_group, &[]);
                if st.shader != 0 {
                    rp.set_bind_group(2, &self.params.bind_group, &[(st.uniform as u64 * pstride) as u32]);
                }
                let start = b.start as u64 * INSTANCE_SIZE;
                rp.set_vertex_buffer(0, self.instances.slice(start..start + b.count as u64 * INSTANCE_SIZE));
                rp.draw(0..4, 0..b.count);
            }
        }

        if virt.is_some() {
            self.blit(&mut encoder, target, target_format, target_px, list);
        }
        self.queue.submit([encoder.finish()]);
    }

    /// Scales the virtual target into the window (letterboxed per `list.present`).
    fn blit(
        &mut self,
        encoder: &mut wgpu::CommandEncoder,
        target: &wgpu::TextureView,
        format: wgpu::TextureFormat,
        px: (u32, u32),
        list: &DrawList,
    ) {
        let (w, h) = (px.0 as f32, px.1 as f32);
        let Some(r) = display::present_rect(&list.present, w, h) else { return };
        let (x0, x1) = (r.dst[0] / w * 2.0 - 1.0, (r.dst[0] + r.dst[2]) / w * 2.0 - 1.0);
        let (yt, yb) = (1.0 - r.dst[1] / h * 2.0, 1.0 - (r.dst[1] + r.dst[3]) / h * 2.0);
        let data = [x0, yt, x1, yb, r.uv[0], r.uv[1], r.uv[2], r.uv[3]];
        self.queue.write_buffer(&self.blit_uniform, 0, bytemuck::cast_slice(&data));

        if !self.blit_pipelines.contains_key(&format) {
            let p = self.device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some("blit pipeline"),
                layout: Some(&self.blit_pipeline_layout),
                vertex: wgpu::VertexState {
                    module: &self.blit_module,
                    entry_point: Some("vs"),
                    compilation_options: Default::default(),
                    buffers: &[],
                },
                fragment: Some(wgpu::FragmentState {
                    module: &self.blit_module,
                    entry_point: Some("fs"),
                    compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState { format, blend: None, write_mask: wgpu::ColorWrites::ALL })],
                }),
                primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleStrip, ..Default::default() },
                depth_stencil: None,
                multisample: wgpu::MultisampleState::default(),
                multiview_mask: None,
                cache: None,
            });
            self.blit_pipelines.insert(format, p);
        }
        let Some(v) = &self.virtual_target else { return };
        let sampler = if list.present.nearest { &self.nearest } else { &self.linear };
        let bg = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("blit bg"),
            layout: &self.blit_layout,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: self.blit_uniform.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&v.view) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::Sampler(sampler) },
            ],
        });
        let mut rp = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("present"),
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view: target,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(unpack_color(list.present.bars.to_be_bytes())),
                    store: wgpu::StoreOp::Store,
                },
            })],
            depth_stencil_attachment: None,
            timestamp_writes: None,
            occlusion_query_set: None,
            multiview_mask: None,
        });
        rp.set_pipeline(&self.blit_pipelines[&format]);
        rp.set_bind_group(0, &bg, &[]);
        rp.draw(0..4, 0..1);
    }

    /// Renders to an offscreen texture of `width` x `height` pixels and reads
    /// back tightly packed RGBA8.
    pub fn render_to_rgba(&mut self, list: &DrawList, shaders: &Shaders, width: u32, height: u32) -> Vec<u8> {
        let texture = self.device.create_texture(&wgpu::TextureDescriptor {
            label: Some("offscreen"),
            size: wgpu::Extent3d { width, height, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: OFFSCREEN_FORMAT,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let target = texture.create_view(&Default::default());
        self.render(&target, OFFSCREEN_FORMAT, (width, height), list, shaders);

        let unpadded = 4 * width;
        let padded = unpadded.next_multiple_of(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT);
        let buffer = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("readback"),
            size: padded as u64 * height as u64,
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        let mut encoder = self.device.create_command_encoder(&Default::default());
        encoder.copy_texture_to_buffer(
            texture.as_image_copy(),
            wgpu::TexelCopyBufferInfo {
                buffer: &buffer,
                layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(padded), rows_per_image: Some(height) },
            },
            wgpu::Extent3d { width, height, depth_or_array_layers: 1 },
        );
        self.queue.submit([encoder.finish()]);

        let slice = buffer.slice(..);
        slice.map_async(wgpu::MapMode::Read, |r| r.expect("map readback"));
        self.device.poll(wgpu::PollType::wait_indefinitely()).expect("poll");
        let mapped = slice.get_mapped_range().expect("mapped range");
        let mut out = Vec::with_capacity((unpadded * height) as usize);
        for row in mapped.chunks(padded as usize).take(height as usize) {
            out.extend_from_slice(&row[..unpadded as usize]);
        }
        drop(mapped);
        buffer.unmap();
        out
    }
}

fn unpack_color(c: [u8; 4]) -> wgpu::Color {
    wgpu::Color { r: c[0] as f64 / 255.0, g: c[1] as f64 / 255.0, b: c[2] as f64 / 255.0, a: c[3] as f64 / 255.0 }
}

/// Creates a headless device (software Vulkan/GL is fine) and renderer.
pub fn headless_renderer() -> Result<Renderer, String> {
    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions::default()))
        .map_err(|e| format!("no GPU adapter: {e}"))?;
    let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
        label: Some("headless"),
        ..Default::default()
    }))
    .map_err(|e| format!("device: {e}"))?;
    Ok(Renderer::new(device, queue, OFFSCREEN_FORMAT))
}
