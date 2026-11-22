local compact_mode = {
  is_compact = false,
  callbacks = {},
}

function compact_mode.set(compact, already_batched)
  compact = not not compact
  if compact_mode.is_compact == compact then return end
  compact_mode.is_compact = compact

  if not already_batched then sbar.begin_config() end
  for _, cb in ipairs(compact_mode.callbacks) do
    cb(compact)
  end
  if not already_batched then sbar.end_config() end
end

function compact_mode.on_change(cb)
  table.insert(compact_mode.callbacks, cb)
  cb(compact_mode.is_compact)
end

return compact_mode
