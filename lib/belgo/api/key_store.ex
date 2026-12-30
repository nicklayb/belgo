defmodule Belgo.Api.KeyStore do
  @moduledoc """
  Holds the API key hashes of `api.yaml` in memory. The file is read when the
  application starts and when `reload/1` is called (the Settings page); it is never
  watched. Generating or revoking a key edits the file and the memory together, on top
  of the file's current content so hand edits waiting for a reload are not lost.

  An invalid file at boot means no key (every request is refused) and is logged.
  """

  use GenServer

  alias Belgo.Api.Key
  alias Belgo.Api.KeyFile

  require Logger

  @type server :: GenServer.server()
  @type generate_error :: :invalid_name | :name_taken | {:file, [String.t()]} | term()

  @doc """
  Starts the store. Options: `:directory` (required) and `:name` (the module name by
  default, `nil` for none).
  """
  @spec start_link(Keyword.t()) :: GenServer.on_start()
  def start_link(options) do
    name = Keyword.get(options, :name, __MODULE__)
    server_options = if name, do: [name: name], else: []
    GenServer.start_link(__MODULE__, Keyword.fetch!(options, :directory), server_options)
  end

  @doc "Returns the name of the key matching a secret, if any."
  @spec authenticate(String.t(), server()) :: {:ok, String.t()} | :error
  def authenticate(secret, server \\ __MODULE__) when is_binary(secret),
    do: GenServer.call(server, {:authenticate, secret})

  @doc "Lists the key names, sorted."
  @spec names(server()) :: [String.t()]
  def names(server \\ __MODULE__), do: GenServer.call(server, :names)

  @doc "Re-reads `api.yaml`; an invalid file keeps the keys already loaded."
  @spec reload(server()) :: :ok | {:error, [String.t()]}
  def reload(server \\ __MODULE__), do: GenServer.call(server, :reload)

  @doc """
  Generates a key and stores its hash under `name`. Returns the secret, which is
  never stored nor shown again.
  """
  @spec generate(String.t(), server()) :: {:ok, String.t()} | {:error, generate_error()}
  def generate(name, server \\ __MODULE__), do: GenServer.call(server, {:generate, name})

  @doc "Removes a key from the file and the memory."
  @spec revoke(String.t(), server()) :: :ok | {:error, :not_found | term()}
  def revoke(name, server \\ __MODULE__), do: GenServer.call(server, {:revoke, name})

  @impl GenServer
  def init(directory) do
    hashes =
      case KeyFile.read(directory) do
        {:ok, hashes} ->
          hashes

        {:error, messages} ->
          Logger.error("[api] keys invalid, none loaded: " <> Enum.join(messages, "; "))
          %{}
      end

    Logger.info("[api] #{map_size(hashes)} API key(s) loaded")
    {:ok, %{directory: directory, hashes: hashes}}
  end

  @impl GenServer
  def handle_call({:authenticate, secret}, _from, state) do
    reply =
      case Enum.find(state.hashes, fn {_name, hash} -> Key.matches?(secret, hash) end) do
        {name, _hash} -> {:ok, name}
        nil -> :error
      end

    {:reply, reply, state}
  end

  def handle_call(:names, _from, state),
    do: {:reply, Enum.sort(Map.keys(state.hashes)), state}

  def handle_call(:reload, _from, state) do
    case KeyFile.read(state.directory) do
      {:ok, hashes} ->
        Logger.info("[api] #{map_size(hashes)} API key(s) reloaded")
        {:reply, :ok, %{state | hashes: hashes}}

      {:error, messages} = error ->
        Logger.error("[api] reload failed, keys unchanged: " <> Enum.join(messages, "; "))
        {:reply, error, state}
    end
  end

  def handle_call({:generate, name}, _from, state) do
    secret = Key.generate()

    with :ok <- validate_name(name),
         {:ok, file_hashes} <- read_file(state.directory),
         :ok <- validate_available(name, file_hashes, state.hashes),
         :ok <- KeyFile.write(state.directory, Map.put(file_hashes, name, Key.hash(secret))) do
      Logger.info("[api] key #{name} generated")
      {:reply, {:ok, secret}, %{state | hashes: Map.put(state.hashes, name, Key.hash(secret))}}
    else
      {:error, _reason} = error -> {:reply, error, state}
    end
  end

  def handle_call({:revoke, name}, _from, state) do
    with {:ok, file_hashes} <- read_file(state.directory),
         true <- Map.has_key?(state.hashes, name) or Map.has_key?(file_hashes, name),
         :ok <- KeyFile.write(state.directory, Map.delete(file_hashes, name)) do
      Logger.info("[api] key #{name} revoked")
      {:reply, :ok, %{state | hashes: Map.delete(state.hashes, name)}}
    else
      false -> {:reply, {:error, :not_found}, state}
      {:error, _reason} = error -> {:reply, error, state}
    end
  end

  defp validate_name(name), do: if(Key.valid_name?(name), do: :ok, else: {:error, :invalid_name})

  defp validate_available(name, file_hashes, memory_hashes) do
    if Map.has_key?(file_hashes, name) or Map.has_key?(memory_hashes, name),
      do: {:error, :name_taken},
      else: :ok
  end

  defp read_file(directory) do
    case KeyFile.read(directory) do
      {:ok, hashes} -> {:ok, hashes}
      {:error, messages} -> {:error, {:file, messages}}
    end
  end
end
