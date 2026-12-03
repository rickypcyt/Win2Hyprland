vim.g.mapleader = " "

-- File search with Ctrl+f (like VSCode)
vim.api.nvim_create_user_command("Find", "Telescope find_files", {})

vim.keymap.set("n", "<C-f>", ":Find<CR>", { noremap = true, silent = true, desc = "Search files" })
vim.keymap.set("i", "<C-f>", "<Esc>:Find<CR>", { noremap = true, silent = true, desc = "Search files" })

-- Search in current directory with :FindHere or Ctrl+Shift+f
vim.api.nvim_create_user_command("FindHere", function()
	local search_dir = vim.fn.expand("%:p:h")
	-- Show notification with the search directory
	vim.schedule(function()
		vim.notify("🔍 " .. search_dir, vim.log.levels.INFO, {
			title = "Searching in:",
			timeout = 2000, -- Show for 2 seconds
			render = "minimal",
		})
	end)
	require("telescope.builtin").find_files({
		cwd = search_dir,
		prompt_title = "Searching: " .. vim.fn.fnamemodify(search_dir, ":t"),
	})
end, {})

vim.keymap.set("v", "<C-a>", "<Esc>ggVG", { desc = "Seleccionar todo" })

vim.keymap.set("i", "<C-a>", "<Esc>ggVG", { desc = "Seleccionar todo" })

vim.keymap.set("n", "<C-a>", "ggVG", { desc = "Seleccionar todo" })

-- Ctrl+S: guardar sin salir del modo actual y sin mover la vista.
-- El formateo ya lo hace format-on-save al escribir; aquí solo se guarda
-- y se devuelve el cursor/scroll a donde estaban.
local function save_keep_view()
	local view = vim.fn.winsaveview()
	vim.cmd("silent! write")
	vim.fn.winrestview(view)
end
vim.keymap.set({ "n", "i", "v" }, "<C-s>", save_keep_view, { desc = "Guardar (sin cambiar de modo)" })

vim.keymap.set("n", " e", ":NvimTreeToggle<CR>", { noremap = true, silent = true, desc = "Toggle NvimTree" })

-- Abrir carpeta (como "Open Folder" de VS Code): hace cd ahí y abre NvimTree.
local function open_folder(dir)
	dir = vim.fn.fnamemodify(vim.fn.expand(dir), ":p")
	if vim.fn.isdirectory(dir) == 0 then
		vim.notify("No existe: " .. dir, vim.log.levels.ERROR)
		return
	end
	vim.cmd("cd " .. vim.fn.fnameescape(dir))
	vim.cmd("NvimTreeOpen " .. vim.fn.fnameescape(dir))
end

-- Buscador de carpetas con Telescope (igual que Find File): escribes y filtra al vuelo.
-- Busca en tu home y en C:/coding (en Arch: ~ y /mnt/c/coding), hasta 4 niveles,
-- sin ocultas ni node_modules. Enter = abrir esa carpeta.
local function folder_picker()
	local roots = vim.fn.has("win32") == 1 and { vim.fn.expand("~"), "C:/coding" }
		or { vim.fn.expand("~"), "/mnt/c/coding" }
	local cmd
	if vim.fn.executable("fd") == 1 then
		cmd = { "fd", "--type", "d", "--max-depth", "4", "--absolute-path", "--exclude", "node_modules", "." }
	elseif vim.fn.executable("fdfind") == 1 then
		cmd = { "fdfind", "--type", "d", "--max-depth", "4", "--absolute-path", "--exclude", "node_modules", "." }
	end
	if cmd then
		vim.list_extend(cmd, roots)
	else
		cmd = { "find" }
		vim.list_extend(cmd, roots)
		vim.list_extend(cmd, { "-maxdepth", "4", "-type", "d", "-not", "-path", "*/.*", "-not", "-path", "*/node_modules*" })
	end

	local pickers = require("telescope.pickers")
	local finders = require("telescope.finders")
	local conf = require("telescope.config").values
	local actions = require("telescope.actions")
	local action_state = require("telescope.actions.state")

	pickers
		.new({}, {
			prompt_title = "Open Folder",
			finder = finders.new_oneshot_job(cmd, {
				-- Rutas con "/" (fd en Windows da "\") y tu home como "~" para que se lean mejor
				entry_maker = function(line)
					local path = line:gsub("\\", "/"):gsub("/$", "")
					local home = vim.fn.expand("~"):gsub("\\", "/")
					local shown = path:sub(1, #home) == home and ("~" .. path:sub(#home + 1)) or path
					return { value = path, path = path, display = shown, ordinal = shown }
				end,
			}),
			sorter = conf.generic_sorter({}),
			previewer = conf.file_previewer({}),
			attach_mappings = function(bufnr)
				actions.select_default:replace(function()
					local entry = action_state.get_selected_entry()
					actions.close(bufnr)
					if entry then
						open_folder(entry.path or entry.value or entry[1])
					end
				end)
				return true
			end,
		})
		:find()
end

-- :OpenFolder abre el buscador; :OpenFolder <ruta> va directo a esa carpeta.
vim.api.nvim_create_user_command("OpenFolder", function(opts)
	if opts.args ~= "" then
		open_folder(opts.args)
	else
		folder_picker()
	end
end, { nargs = "?", complete = "dir", desc = "Abrir carpeta y mostrar NvimTree" })
vim.keymap.set("n", "<leader>o", "<cmd>OpenFolder<CR>", { desc = "Abrir carpeta" })

-- Shift + rueda: moverse horizontalmente (solo se nota con 'nowrap', con wrap no hay nada a los lados)
for _, mode in ipairs({ "n", "v", "i" }) do
	vim.keymap.set(mode, "<S-ScrollWheelDown>", "<ScrollWheelRight>", { desc = "Scroll a la derecha" })
	vim.keymap.set(mode, "<S-ScrollWheelUp>", "<ScrollWheelLeft>", { desc = "Scroll a la izquierda" })
end
