defmodule BelgoWeb.ApiTest do
  use BelgoWeb.ConnCase

  import ExUnit.CaptureLog

  alias Belgo.Api.KeyStore

  @moduletag :capture_log

  @key_name "krusty_app"

  setup %{conn: conn} do
    {:ok, secret} = KeyStore.generate(@key_name)
    on_exit(fn -> KeyStore.revoke(@key_name) end)

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{secret}")
      |> put_req_header("content-type", "application/json")

    {:ok, conn: conn, secret: secret}
  end

  defp graphql(conn, query, variables \\ %{}) do
    conn
    |> post("/graphql", Jason.encode!(%{query: query, variables: variables}))
    |> json_response(200)
  end

  test "refuses requests without a known key", %{conn: conn} do
    anonymous = delete_req_header(conn, "authorization")
    assert %{"errors" => _errors} = json_response(post(anonymous, "/graphql", "{}"), 401)

    wrong = put_req_header(conn, "authorization", "Bearer belgo_wrong")
    assert 401 == post(wrong, "/graphql", "{}").status

    basic = put_req_header(conn, "authorization", "Basic abc")
    assert 401 == post(basic, "/graphql", "{}").status
  end

  test "logs the name of the key of each request", %{conn: conn} do
    previous = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous) end)

    log = capture_log(fn -> graphql(conn, "{ devices { id } }") end)
    assert log =~ "[api] [#{@key_name}] POST /graphql"
  end

  test "devices lists every device without search", %{conn: conn} do
    assert %{"data" => %{"devices" => devices}} =
             graphql(conn, "{ devices { id name kind interfaces { mac } } }")

    ids = Enum.map(devices, & &1["id"])
    assert "burns-node" in ids
    assert "power-plant" in ids

    burns_node = Enum.find(devices, &(&1["id"] == "burns-node"))

    assert %{"name" => "Burns Node", "interfaces" => [%{"mac" => "02:00:00:00:00:10"} | _]} =
             burns_node
  end

  test "devices searches by name, hostname, MAC…", %{conn: conn} do
    query = "query($search: String) { devices(search: $search) { id } }"

    assert %{"data" => %{"devices" => [%{"id" => "burns-node"}]}} =
             graphql(conn, query, %{search: "burns"})

    assert %{"data" => %{"devices" => [%{"id" => "burns-node"}]}} =
             graphql(conn, query, %{search: "020000000010"})

    assert %{"data" => %{"devices" => []}} = graphql(conn, query, %{search: "no such device"})
  end

  test "wakeOnLan sends the magic packet", %{conn: conn} do
    Phoenix.PubSub.subscribe(Belgo.PubSub, Belgo.Fixtures.WakeOnLan.topic())

    assert %{
             "data" => %{
               "wakeOnLan" => %{"status" => status, "device" => %{"id" => "burns-node"}}
             }
           } =
             graphql(
               conn,
               ~s|mutation { wakeOnLan(deviceId: "burns-node") { status device { id } } }|
             )

    assert status in ~w(WATCHING ALREADY_WATCHING)
    assert_receive {:magic_packet, packet, _addresses}
    assert 102 == byte_size(packet)
  end

  test "wakeOnLan reports unknown devices and devices without MAC", %{conn: conn} do
    mutation = "mutation($id: String!) { wakeOnLan(deviceId: $id) { status } }"

    assert %{"errors" => [%{"message" => "Device not found", "extensions" => extensions}]} =
             graphql(conn, mutation, %{id: "ned-flanders"})

    assert %{"code" => "DEVICE_NOT_FOUND"} = extensions

    assert %{"errors" => [%{"extensions" => %{"code" => "NO_MAC_ADDRESS"}}]} =
             graphql(conn, mutation, %{id: "power-plant"})
  end
end
