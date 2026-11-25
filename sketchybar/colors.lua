return {
  black       = 0xff121320,
  white       = 0xfff2f3f6,
  red         = 0xfffc5d7c,
  green       = 0xffa3e49b,
  blue        = 0xff9ccdfb,
  yellow      = 0xfff6df94,
  orange      = 0xfffca07a,
  magenta     = 0xffa0a5e3,
  grey        = 0xff6871d3,
  transparent = 0x00000000,

  -- Theme palette (FullSize, accent: #a0a5e3)
  lavender       = 0xffa0a5e3,
  lavender_light = 0xffc9ccec,
  lavender_dim   = 0xff6871d3,
  lilac          = 0xffab90de,
  arch           = 0xffa0a5e3,
  arch_dark      = 0xff242641,

  -- Island pill background
  island         = 0xd9121320,
  island_border  = 0x44a0a5e3,

  -- Workspace toggle-button shading (synced with active theme)
  space_active_bg     = 0xf2505376,
  space_active_border = 0xb3a0a5e3,
  space_hover_bg      = 0xd93a3c57,
  space_hover_border  = 0x66a0a5e3,
  space_occupied_bg   = 0x781e1f35,

  bar = {
    bg     = 0x00000000,
    border = 0x00000000,
  },
  popup = {
    bg     = 0xf2121320,
    border = 0x55a0a5e3,
  },
  bg1 = 0xff191b2d,
  bg2 = 0xff242641,

  with_alpha = function(color, alpha)
    if alpha > 1.0 or alpha < 0.0 then return color end
    return (color & 0x00ffffff) | (math.floor(alpha * 255.0) << 24)
  end,
}
