defmodule Belgo.Api.KeyFile do
  @moduledoc """
  Reads and writes `api.yaml`, next to the inventory files: the hash of every API key,
  by name.

      api_keys:
        app_one: "<hash of key>"
        second_app: "<hash of key>"

  A missing file means no key. Names are written sorted, so git diffs stay clean.
  """

  alias Belgo.Api.Key

  @file_name "api.yaml"
  @header "Managed by Belgo (API keys, hashed). Reload Belgo to apply hand edits."

  @type hashes :: %{String.t() => String.t()}

  @doc "Returns the path of the file in a data directory."
  @spec path(Path.t()) :: Path.t()
  def path(directory), do: Path.join(directory, @file_name)

  @doc "Reads the hashes by key name; every problem of the file is reported."
  @spec read(Path.t()) :: {:ok, hashes()} | {:error, [String.t()]}
  def read(directory) do
    path = path(directory)

    if File.exists?(path) do
      case YamlElixir.read_from_file(path) do
        {:ok, document} -> parse(document)
        {:error, error} -> {:error, ["#{@file_name}: #{Exception.message(error)}"]}
      end
    else
      {:ok, %{}}
    end
  end

  @doc "Writes the hashes atomically."
  @spec write(Path.t(), hashes()) :: :ok | {:error, term()}
  def write(directory, hashes) do
    path = path(directory)
    temporary_path = path <> ".tmp"

    with :ok <- File.mkdir_p(directory),
         :ok <-
           File.write(
             temporary_path,
             Ymlr.document!({@header, %{"api_keys" => hashes}}, sort_maps: true)
           ) do
      File.rename(temporary_path, path)
    end
  end

  defp parse(nil), do: {:ok, %{}}
  defp parse(%{"api_keys" => nil}), do: {:ok, %{}}
  defp parse(%{"api_keys" => keys}) when is_map(keys), do: parse_keys(keys)
  defp parse(%{} = document) when map_size(document) == 0, do: {:ok, %{}}
  defp parse(_document), do: {:error, ["#{@file_name}: expected an `api_keys` mapping"]}

  defp parse_keys(keys) do
    entries = Enum.map(keys, fn {name, hash} -> {to_string(name), hash} end)

    case for({name, hash} <- entries, not valid_entry?(name, hash), do: name) do
      [] -> {:ok, Map.new(entries)}
      names -> {:error, Enum.map(names, &"#{@file_name} (#{&1}): invalid name or hash")}
    end
  end

  defp valid_entry?(name, hash), do: Key.valid_name?(name) and is_binary(hash) and hash != ""
end
