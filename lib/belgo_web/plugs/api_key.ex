defmodule BelgoWeb.Plugs.ApiKey do
  @moduledoc """
  Authenticates API requests with `Authorization: Bearer <key>` against the hashes of
  `api.yaml` (`Belgo.Api.KeyStore`). Halts with `401` (JSON) otherwise. Every accepted
  request logs the name of its key; the name is also in the GraphQL context
  (`:api_key_name`).
  """

  @behaviour Plug

  import Plug.Conn

  alias Belgo.Api.KeyStore

  require Logger

  @impl Plug
  def init(options), do: options

  @impl Plug
  def call(conn, _options) do
    with {:ok, secret} <- bearer_token(conn),
         {:ok, name} <- KeyStore.authenticate(secret) do
      Logger.info("[api] [#{name}] #{conn.method} #{conn.request_path}")

      conn
      |> assign(:api_key_name, name)
      |> Absinthe.Plug.put_options(context: %{api_key_name: name})
    else
      :error ->
        Logger.warning("[api] request refused (#{conn.method} #{conn.request_path})")

        conn
        |> put_resp_content_type("application/json")
        |> send_resp(:unauthorized, Jason.encode!(%{errors: [%{message: "Unauthorized"}]}))
        |> halt()
    end
  end

  defp bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> secret | _rest] when secret != "" -> {:ok, String.trim(secret)}
      _missing -> :error
    end
  end
end
