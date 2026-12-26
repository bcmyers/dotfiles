-- Home Manager supplies full commit pins. Keep even the runtime path empty
-- until the whole set passes verification. load=false would run :packadd!.
local specs = ...
local paths = {}
vim.pack.add(specs, {
	confirm = false,
	load = function(plugin)
		paths[plugin.spec.name] = plugin.path
	end,
})

local function at_pin(spec)
	local path = assert(paths[spec.name], "Missing plugin " .. spec.name)
	assert(#spec.version == 40 and spec.version:match("^%x+$"), "Invalid pin for " .. spec.name)
	-- vim.pack.get().rev reflects the lockfile, not necessarily Git HEAD.
	local checkout = vim.system({ "git", "-C", path, "rev-parse", "HEAD" }, { text = true }):wait()
	assert(checkout.code == 0, "Cannot inspect plugin " .. spec.name)
	return vim.trim(checkout.stdout) == spec.version
end

local changed = {}
for _, spec in ipairs(specs) do
	if not at_pin(spec) then
		table.insert(changed, spec.name)
	end
end
if #changed > 0 then
	vim.pack.update(changed, { target = "version", force = true })
	for _, spec in ipairs(specs) do
		assert(at_pin(spec), "Failed to synchronize " .. spec.name .. " to " .. spec.version)
	end
end

-- Make dependencies discoverable before sourcing any plugin scripts.
for _, spec in ipairs(specs) do
	vim.cmd.packadd({ spec.name, bang = true })
end
for _, spec in ipairs(specs) do
	vim.cmd.packadd(spec.name)
end
