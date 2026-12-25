-- Personal-only hosted AI completion. This file is appended to init.lua by
-- users/bcmyers/neovim.nix and is deliberately absent from the work profile.
vim.keymap.set("i", "<C-u>", function()
	return vim.fn["codeium#Accept"]()
end, { expr = true, silent = true, desc = "Accept AI suggestion" })

vim.keymap.set("i", "<C-]>", function()
	return vim.fn["codeium#CycleCompletions"](1)
end, { expr = true, silent = true, desc = "Cycle AI suggestions" })
