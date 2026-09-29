local M = {}

-- Registry of available adapters
M.adapters = {}

-- Register a new adapter
-- Required methods:
--   - parse_url(url) - Parse database URL into connection parameters
--   - build_command(parsed, opts) - Build command-line invocation
--   - format_results(output, opts) - Format query results
-- Optional methods (for completion support):
--   - get_tables(parsed) - Get list of tables { schema, name }
--   - get_columns(parsed, opts) - Get columns for table (opts: schema, table)
--   - get_schemas(parsed) - Get list of schemas
--   - test_connection(parsed) - Test database connection
function M.register(scheme, adapter)
  if not adapter.parse_url then
    error('Adapter must implement parse_url()')
  end
  if not adapter.build_command then
    error('Adapter must implement build_command()')
  end
  if not adapter.format_results then
    error('Adapter must implement format_results()')
  end

  M.adapters[scheme] = adapter
end

-- Get adapter for a URL
function M.get_adapter(url)
  if type(url) ~= 'string' then
    return nil, 'URL must be a string'
  end
  
  local scheme = url:match('^([^:]+):')
  if not scheme then
    return nil, 'Invalid URL: missing scheme'
  end
  
  scheme = scheme:lower()
  local adapter = M.adapters[scheme]
  
  if not adapter then
    return nil, string.format('No adapter found for scheme: %s', scheme)
  end
  
  return adapter, nil
end

-- Parse a database URL
function M.parse_url(url)
  local adapter, err = M.get_adapter(url)
  if not adapter then
    return nil, err
  end
  
  return adapter.parse_url(url)
end

-- Build command for executing a query
function M.build_command(url, opts)
  local adapter, err = M.get_adapter(url)
  if not adapter then
    return nil, err
  end
  
  local parsed, parse_err = adapter.parse_url(url)
  if not parsed then
    return nil, parse_err
  end
  
  return adapter.build_command(parsed, opts or {})
end

-- Format query results
function M.format_results(url, output, opts)
  local adapter, err = M.get_adapter(url)
  if not adapter then
    return output -- Return raw output if no adapter
  end
  
  return adapter.format_results(output, opts or {})
end

-- Test connection asynchronously; callback(success, err)
function M.test_connection(url, callback)
  local adapter, err = M.get_adapter(url)
  if not adapter then
    callback(false, err)
    return
  end

  local parsed, parse_err = adapter.parse_url(url)
  if not parsed then
    callback(false, parse_err)
    return
  end

  if adapter.test_connection then
    adapter.test_connection(parsed, callback)
    return
  end

  -- Default: try to build command as a connection test
  local cmd, cmd_err = adapter.build_command(parsed, { test = true })
  callback(cmd ~= nil, cmd_err)
end

-- Get list of available adapters
function M.available_adapters()
  local schemes = {}
  for scheme, _ in pairs(M.adapters) do
    table.insert(schemes, scheme)
  end
  table.sort(schemes)
  return schemes
end

return M

