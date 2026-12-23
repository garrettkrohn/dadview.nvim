local M = {}
local state = require("dadview.state")
local db = require("dadview.db")
local queryBuffer = require("dadview.views.queryBuffer")

-- Load connections from vim.g.dbs
function M.load_connections()
	local dbs = vim.g.dbs
	if not dbs or type(dbs) ~= "table" then
		state.state.connections = {}
		return
	end

	state.state.connections = dbs
end

-- Find connection by name (supports partial matching)
function M.find_connection(pattern)
	M.load_connections()

	if not pattern or pattern == "" then
		return nil
	end

	-- First try exact match
	for _, conn in ipairs(state.state.connections) do
		if conn.name == pattern then
			return conn
		end
	end

	-- Then try partial match (case insensitive)
	local pattern_lower = pattern:lower()
	for _, conn in ipairs(state.state.connections) do
		if conn.name:lower():match(pattern_lower) then
			return conn
		end
	end

	return nil
end

-- Set the active database connection
function M.set_connection(connection, opts)
	opts = opts or {}

	if not connection then
		vim.notify("DadView: No connection provided", vim.log.levels.ERROR)
		return
	end

	if not connection.url then
		vim.notify("DadView: Connection missing URL: " .. (connection.name or "unknown"), vim.log.levels.ERROR)
		return
	end

	-- Open query buffer immediately so the user isn't waiting
	local bufnr = nil
	if opts.open_query_buffer ~= false then
		bufnr = queryBuffer.new_query_buffer({ conn_name = connection.name })
		if bufnr then
			vim.b[bufnr].dadview_connecting = true
		end
	end

	vim.notify("DadView: connecting to " .. connection.name .. "…")

	db.test_connection(connection.url, function(success, err)
		if not success then
			if bufnr then
				vim.b[bufnr].dadview_connecting = nil
			end
			vim.notify(
				"DadView: failed to connect to " .. connection.name .. ": " .. (err or "unknown error"),
				vim.log.levels.ERROR
			)
			return
		end

		vim.g.db = connection.url
		state.state.current_connection = connection

		if bufnr then
			vim.b[bufnr].db = connection.url
			vim.b[bufnr].dadview_connecting = nil
		end

		vim.notify("DadView: connected to " .. connection.name)
	end)
end

return M
