local Methods = vim.lsp.protocol.Methods

-- A Lua LSP transport. Each queued reply acknowledges the real client's request
-- before invoking its response handler, just as the RPC transport does.
return function(capabilities, respond)
  local sessions = {}
  local function transport(dispatchers, config)
    local session = { requests = {}, cancelled = {}, root = config.root_dir, stopped = false }
    sessions[#sessions + 1] = session
    local request_id = 0

    local function exit()
      session.stopped = true
      dispatchers.on_exit(0, 0)
    end

    function session.refresh_lenses()
      dispatchers.server_request(Methods.workspace_codeLens_refresh)
    end

    function session.progress(kind)
      dispatchers.notification(Methods.dollar_progress, {
        token = 'indexing',
        value = { kind = kind, title = 'indexing' },
      })
    end

    return {
      request = function(method, params, callback, complete)
        request_id = request_id + 1
        local id = request_id
        local function reply(err, result)
          if complete then
            complete(id)
            complete = nil
          end
          callback(err, result, id)
        end

        if method == Methods.initialize then
          session.init_options = params.initializationOptions
          vim.schedule(function()
            reply(nil, { capabilities = capabilities })
          end)
        elseif method == Methods.shutdown then
          session.shutdown = true
          vim.schedule(reply)
        else
          session.requests[#session.requests + 1] =
            { id = id, method = method, params = params, reply = reply }
          if respond and respond(method, params, reply) == false then
            return false
          end
        end
        return true, id
      end,
      notify = function(method, params)
        if method == Methods.dollar_cancelRequest then
          session.cancelled[#session.cancelled + 1] = params.id
        end
        if method == Methods.exit then
          exit()
        end
        return true
      end,
      is_closing = function()
        return session.stopped
      end,
      terminate = function()
        session.forced = true
        exit()
      end,
    }
  end

  return transport, sessions
end
