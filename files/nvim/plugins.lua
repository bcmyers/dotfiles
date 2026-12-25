-- Home Manager supplies the complete set of plugins for this account.
local specs = ...
vim.pack.add(specs, { load = false, confirm = false })

-- Existing plugin checkouts are not moved to changed pins by vim.pack.add.
-- Synchronize only explicit commit pins, before loading any plugin code.
local installed_plugins = vim.pack.get(nil, { info = false })
local changed_pins = {}
for _, plugin in ipairs(installed_plugins) do
	local pin = plugin.spec.version
	if plugin.active and type(pin) == "string" and #pin == 40 and pin:match("^%x+$") then
		-- vim.pack.get().rev reflects the lockfile, not necessarily Git HEAD.
		local checkout = vim.system({ "git", "-C", plugin.path, "rev-parse", "HEAD" }, { text = true }):wait()
		assert(checkout.code == 0, "Cannot inspect plugin " .. plugin.spec.name)
		if vim.trim(checkout.stdout) ~= pin then
			table.insert(changed_pins, plugin.spec.name)
		end
	end
end
if #changed_pins > 0 then
	vim.pack.update(changed_pins, { target = "version", force = true })
end
for _, plugin in ipairs(installed_plugins) do
	if plugin.active then
		vim.cmd.packadd(plugin.spec.name)
	end
end
