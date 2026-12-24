--!strict
-- Cria (ou reaproveita) os remotes em ReplicatedStorage.IFSul.Remotes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RemoteRegistry = {}

local function folder(): Folder
	local root = ReplicatedStorage:WaitForChild("IFSul")
	local existing = root:FindFirstChild("Remotes")
	if existing then
		return existing :: Folder
	end
	local created = Instance.new("Folder")
	created.Name = "Remotes"
	created.Parent = root
	return created
end

local function ensure(className: string, name: string): Instance
	local parent = folder()
	local existing = parent:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	local created = Instance.new(className :: any) :: Instance
	created.Name = name
	created.Parent = parent
	return created
end

function RemoteRegistry.Event(name: string): RemoteEvent
	return ensure("RemoteEvent", name) :: RemoteEvent
end

function RemoteRegistry.Unreliable(name: string): UnreliableRemoteEvent
	return ensure("UnreliableRemoteEvent", name) :: UnreliableRemoteEvent
end

function RemoteRegistry.Function(name: string): RemoteFunction
	return ensure("RemoteFunction", name) :: RemoteFunction
end

return RemoteRegistry
