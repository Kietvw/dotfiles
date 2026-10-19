-- lspconfig's handler gives up after ~1s (and never resets its retry counter),
-- but vtsls takes longer than that to start on Windows. Wait up to 10s per request.
local config = {
	on_init = function(client)
		client.handlers["tsserver/request"] = function(_, result, context)
			local function forward(attempt)
				local ts_client = vim.lsp.get_clients({ bufnr = context.bufnr, name = "vtsls" })[1]

				if not ts_client then
					if attempt < 100 then
						vim.defer_fn(function()
							forward(attempt + 1)
						end, 100)
					else
						vim.notify("Could not find `vtsls` lsp client required by `vue_ls`.", vim.log.levels.ERROR)
					end
					return
				end

				local id, command, payload = unpack(unpack(result))
				ts_client:exec_cmd({
					title = "vue_request_forward",
					command = "typescript.tsserverRequest",
					arguments = { command, payload },
				}, { bufnr = context.bufnr }, function(_, r)
					client:notify("tsserver/response", { { id, r and r.body } })
				end)
			end

			forward(0)
		end
	end,

	-- Ask vue_ls for the closing tag after typing `>` or `/` (what VS Code does via volar/client/autoInsert)
	on_attach = function(client, bufnr)
		local group = vim.api.nvim_create_augroup("my.vue_autoinsert." .. bufnr, { clear = true })
		local typed

		vim.api.nvim_create_autocmd("InsertCharPre", {
			group = group,
			buffer = bufnr,
			callback = function()
				typed = vim.v.char
			end,
		})

		vim.api.nvim_create_autocmd("TextChangedI", {
			group = group,
			buffer = bufnr,
			callback = function()
				local char = typed
				typed = nil
				if char ~= ">" and char ~= "/" then
					return
				end

				local row, col = unpack(vim.api.nvim_win_get_cursor(0))
				local line = vim.api.nvim_get_current_line()
				if line:sub(col, col) ~= char then
					return
				end

				-- The server expects UTF-16 offsets into the whole document
				local prefix = line:sub(1, col)
				local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row - 1, false)
				table.insert(lines, prefix)
				local offset = vim.str_utfindex(table.concat(lines, "\n"), "utf-16")

				local tick = vim.b[bufnr].changedtick
				client:request("volar/client/autoInsert", {
					textDocument = { uri = vim.uri_from_bufnr(bufnr) },
					selection = { line = row - 1, character = vim.str_utfindex(prefix, "utf-16") },
					change = { rangeOffset = offset - 1, rangeLength = 0, text = char },
				}, function(err, result)
					if err or type(result) ~= "string" then
						return
					end
					if vim.b[bufnr].changedtick ~= tick or vim.api.nvim_get_current_buf() ~= bufnr then
						return
					end
					if not vim.api.nvim_get_mode().mode:match("^i") then
						return
					end
					vim.snippet.expand(result)
				end, bufnr)
			end,
		})
	end,
}

-- nvim-lspconfig's lsp/vue_ls.lua comes later in runtimepath and would override
-- on_init, so register explicitly (vim.lsp.config() always wins)
vim.lsp.config("vue_ls", config)

return config
