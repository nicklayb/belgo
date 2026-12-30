defmodule Belgo.Api.Key do
  @moduledoc """
  API keys: random secrets, only their SHA-256 hash is stored (`api.yaml`). A key is
  shown once when generated. Keys are long random values, so a plain (fast) hash is
  enough: there is nothing to brute force.

  Pure functions.
  """

  @prefix "belgo_"
  @secret_bytes 32
  @name_format ~r/\A[a-z0-9][a-z0-9_-]{0,63}\z/

  @doc "Generates a new random key."
  @spec generate() :: String.t()
  def generate,
    do: @prefix <> Base.url_encode64(:crypto.strong_rand_bytes(@secret_bytes), padding: false)

  @doc "Hashes a key (lowercase hexadecimal SHA-256)."
  @spec hash(String.t()) :: String.t()
  def hash(key) when is_binary(key), do: Base.encode16(:crypto.hash(:sha256, key), case: :lower)

  @doc "Returns `true` when the key matches a stored hash (constant time)."
  @spec matches?(String.t(), String.t()) :: boolean()
  def matches?(key, stored_hash) when is_binary(key) and is_binary(stored_hash),
    do: Plug.Crypto.secure_compare(hash(key), stored_hash)

  def matches?(_key, _stored_hash), do: false

  @doc "Returns `true` for a usable key name: lowercase letters, digits, `-` and `_`."
  @spec valid_name?(any()) :: boolean()
  def valid_name?(name) when is_binary(name), do: Regex.match?(@name_format, name)
  def valid_name?(_name), do: false
end
