---@meta
---@module "git_helpers"
--- Shared Git repository discovery, ref resolution, and branch helpers.
local M = {}

--- Finds the Git repository root for the current buffer or working directory.
---@param notify_title? string Optional notification title when not in a repo.
---@param opts? { silent?: boolean } Optional settings (`silent = true` suppresses warning).
---@return string|nil root Absolute path to git root, or nil if not in a repository.
function M.get_git_root(notify_title, opts)
  local root = vim.fs.root(0, { ".git" }) or vim.fs.root((vim.uv or vim.loop).cwd(), { ".git" })
  if not root then
    if not (opts and opts.silent) then
      vim.notify("Not in a git repository", vim.log.levels.WARN, { title = notify_title or "Git" })
    end
    return nil
  end
  return vim.fs.normalize(root)
end

--- Resolves a branch name or revision to a valid git reference.
--- Checks local ref first, then origin/<ref>. Supports `..` and `...` ranges.
---@param git_root string
---@param ref_name string
---@return string? resolved_ref
function M.resolve_ref(git_root, ref_name)
  ref_name = vim.trim(ref_name or "")
  if ref_name == "" then
    return nil
  end

  -- If it's already an explicit range with .. or ..., resolve both endpoints
  if ref_name:find("%.%.%.") then
    local a, b = ref_name:match("^(.-)%.%.%.(.*)$")
    local ra = M.resolve_ref(git_root, a) or a
    local rb = (b == "" or b == "HEAD") and "HEAD" or (M.resolve_ref(git_root, b) or b)
    return ra .. "..." .. rb
  elseif ref_name:find("%.%.") then
    local a, b = ref_name:match("^(.-)%.%.(.*)$")
    local ra = M.resolve_ref(git_root, a) or a
    local rb = (b == "" or b == "HEAD") and "HEAD" or (M.resolve_ref(git_root, b) or b)
    return ra .. ".." .. rb
  end

  -- 1. Check if exact ref is valid locally
  vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", ref_name })
  if vim.v.shell_error == 0 then
    return ref_name
  end

  -- 2. Check if origin/<ref_name> is valid
  vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", "origin/" .. ref_name })
  if vim.v.shell_error == 0 then
    return "origin/" .. ref_name
  end

  return nil
end

--- Discovers the likely default branch (e.g. main, master, develop, or origin/HEAD).
---@param git_root string
---@return string default_branch
function M.get_default_branch(git_root)
  -- 1. Try symbolic ref for origin/HEAD
  local ref = vim.fn.systemlist({ "git", "-C", git_root, "symbolic-ref", "--short", "refs/remotes/origin/HEAD" })[1]
  if vim.v.shell_error == 0 and ref and ref ~= "" then
    local branch = ref:gsub("^origin/", "")
    if branch ~= "" then
      return branch
    end
  end

  -- 2. Check candidate branches in common order of likelihood
  for _, candidate in ipairs({ "main", "master", "develop", "dev" }) do
    vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", candidate })
    if vim.v.shell_error == 0 then
      return candidate
    end
    vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", "origin/" .. candidate })
    if vim.v.shell_error == 0 then
      return candidate
    end
  end

  return "main"
end

--- Returns the name of the currently checked out branch.
---@param git_root string
---@return string
function M.get_current_branch(git_root)
  local branch = vim.fn.systemlist({ "git", "-C", git_root, "branch", "--show-current" })[1]
  return branch or ""
end

--- Returns a list of git branches (local and remote) for completion/picking.
---@param git_root string
---@return string[]
function M.get_branches(git_root)
  local branches = {}
  local out = vim.fn.systemlist({ "git", "-C", git_root, "branch", "-a", "--format=%(refname:short)" })
  if vim.v.shell_error == 0 then
    for _, b in ipairs(out) do
      b = vim.trim(b)
      if b ~= "" and not b:find("^origin/HEAD") and not b:find("%*") then
        table.insert(branches, b)
      end
    end
  end
  return branches
end

return M
