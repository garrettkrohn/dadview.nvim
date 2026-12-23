local M = {}
local state = require("dadview.state")
local resultBuffer = require("dadview.views.resultBuffer")
local db = require("dadview.db")

local highlight_ns = vim.api.nvim_create_namespace("dadview_query")
vim.api.nvim_set_hl(0, "DadViewRunning", { link = "Visual", default = true })

-- Convert a 0-indexed byte offset in full_text to a 0-indexed line number
local function offset_to_line(lines, offset)
	local pos = 0
	for i, line in ipairs(lines) do
		local next_pos = pos + #line + 1
		if offset < next_pos then
			return i - 1
		end
		pos = next_pos
	end
	return #lines - 1
end

local function _run_query(bufnr, query_text, hl_range)
	if vim.b[bufnr].dadview_connecting then
		print("DadView: connection pending…")
		return
	end

	local db_url = vim.g.db
	if not db_url then
		print("DadView: No database connection set. Connect to a database first.")
		return
	end

	if state.state.active_queries[bufnr] then
		print("DadView: Query already running for this buffer. Press <C-c> to cancel.")
		return
	end

	if query_text:match("^%s*$") then
		print("DadView: Nothing to run")
		return
	end

	-- Highlight the query range
	vim.api.nvim_buf_clear_namespace(bufnr, highlight_ns, 0, -1)
	if hl_range then
		for line = hl_range[1], hl_range[2] do
			vim.api.nvim_buf_add_highlight(bufnr, highlight_ns, "DadViewRunning", line, 0, -1)
		end
	end

	local result_bufnr = resultBuffer.get_or_create_result_buffer(bufnr)

	vim.api.nvim_buf_set_option(result_bufnr, "modifiable", true)
	vim.api.nvim_buf_set_lines(result_bufnr, 0, -1, false, {
		"-- Running query...",
		"-- Press <C-c> to cancel",
		"",
	})
	vim.api.nvim_buf_set_option(result_bufnr, "modifiable", false)

	print("DadView: Running query...")
	local start_time = vim.fn.reltime()

	local query_id = db.execute_query(db_url, {
		input = query_text,
		is_file = false,
		on_exit = function(result)
			state.state.active_queries[bufnr] = nil

			local runtime = vim.fn.reltimefloat(vim.fn.reltime(start_time))
			local output_lines = {}

			if result.success then
				table.insert(output_lines, string.format("-- Query completed in %.3fs", runtime))
				table.insert(output_lines, "")

				local result_lines = vim.split(result.stdout, "\n", { plain = true })
				vim.list_extend(output_lines, result_lines)

				print(string.format("DadView: Query completed in %.3fs", runtime))
			else
				table.insert(output_lines, string.format("-- Query failed after %.3fs", runtime))
				table.insert(output_lines, "")
				table.insert(output_lines, "-- ERROR:")

				local error_lines = vim.split(result.error or result.stderr or "Unknown error", "\n", { plain = true })
				for _, line in ipairs(error_lines) do
					table.insert(output_lines, "-- " .. line)
				end

				print("DadView: Query failed - see result buffer for details")
			end

			vim.schedule(function()
				vim.api.nvim_buf_clear_namespace(bufnr, highlight_ns, 0, -1)
				if vim.api.nvim_buf_is_valid(result_bufnr) then
					vim.api.nvim_buf_set_option(result_bufnr, "modifiable", true)
					vim.api.nvim_buf_set_lines(result_bufnr, 0, -1, false, output_lines)
					vim.api.nvim_buf_set_option(result_bufnr, "modifiable", false)
				end
			end)

			state.state.query_results[bufnr] = result
		end,
	})

	state.state.active_queries[bufnr] = query_id
end

function M.execute_query_buffer(bufnr)
	bufnr = bufnr or vim.api.nvim_get_current_buf()
	local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
	local query_text = table.concat(lines, "\n")
	_run_query(bufnr, query_text, { 0, #lines - 1 })
end

function M.execute_query_at_cursor(bufnr)
	bufnr = bufnr or vim.api.nvim_get_current_buf()

	local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
	local full_text = table.concat(lines, "\n")

	local cursor_row = vim.api.nvim_win_get_cursor(0)[1] - 1 -- 0-indexed
	local cursor_col = vim.api.nvim_win_get_cursor(0)[2]     -- 0-indexed byte col

	-- cursor_offset: 0-indexed byte position of cursor char in full_text
	-- full_text:sub(1, cursor_offset) = text strictly before the cursor char
	local cursor_offset = cursor_col
	for i = 0, cursor_row - 1 do
		cursor_offset = cursor_offset + #lines[i + 1] + 1
	end

	local before = full_text:sub(1, cursor_offset)
	local prev_semi_pos = before:match(".*();") -- 1-indexed pos of last ';' strictly before cursor

	local next_semi_pos = full_text:find(";", cursor_offset + 1, true) -- 1-indexed pos of ';' at/after cursor

	-- q_start/q_end: 1-indexed Lua positions of the extracted query in full_text
	local q_start, q_end

	if prev_semi_pos then
		local gap = full_text:sub(prev_semi_pos + 1, cursor_offset)
		if gap:match("^%s*$") then
			-- Cursor is in whitespace after a statement — run the statement above
			local prev_prev = full_text:sub(1, prev_semi_pos - 1):match(".*;()")
			q_start = (prev_prev or 0) + 1
			q_end = prev_semi_pos
		else
			-- Cursor is inside a statement
			q_start = prev_semi_pos + 1
			q_end = next_semi_pos or #full_text
		end
	else
		-- No ';' before cursor — take from start of file to next ';' (or end)
		q_start = 1
		q_end = next_semi_pos or #full_text
	end

	local query_text = full_text:sub(q_start, q_end):match("^%s*(.-)%s*$")

	if not query_text or query_text == "" then
		query_text = full_text
		q_start = 1
		q_end = #full_text
	end

	local raw = full_text:sub(q_start, q_end)
	local leading_ws = #(raw:match("^%s*") or "")
	local hl_range = {
		offset_to_line(lines, q_start - 1 + leading_ws),
		offset_to_line(lines, q_end - 1),
	}

	_run_query(bufnr, query_text, hl_range)
end

function M.execute_query_selection(bufnr)
	bufnr = bufnr or vim.api.nvim_get_current_buf()

	-- '< and '> are only reliable after leaving visual mode; this is called from a keymap so they are set
	local start_pos = vim.api.nvim_buf_get_mark(bufnr, "<")
	local end_pos = vim.api.nvim_buf_get_mark(bufnr, ">")

	local start_row = start_pos[1] - 1 -- 0-indexed
	local end_row = end_pos[1] - 1

	local lines = vim.api.nvim_buf_get_lines(bufnr, start_row, end_row + 1, false)

	if #lines == 0 then
		print("DadView: No selection found")
		return
	end

	-- Trim to column bounds for the first and last line
	local end_col = end_pos[2]
	lines[#lines] = lines[#lines]:sub(1, end_col + 1)

	local start_col = start_pos[2]
	lines[1] = lines[1]:sub(start_col + 1)

	local query_text = table.concat(lines, "\n")
	_run_query(bufnr, query_text, { start_row, end_row })
end

-- Cancel query for buffer
function M.cancel_query(bufnr)
	bufnr = bufnr or vim.api.nvim_get_current_buf()

	local query_id = state.state.active_queries[bufnr]
	if not query_id then
		print("DadView: No active query for this buffer")
		return
	end

	local success, err = db.cancel_query(query_id)
	if success then
		state.state.active_queries[bufnr] = nil
		vim.api.nvim_buf_clear_namespace(bufnr, highlight_ns, 0, -1)
		print("DadView: Query cancelled")
	else
		print("DadView: Failed to cancel query: " .. (err or "unknown error"))
	end
end

return M
