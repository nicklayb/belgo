defmodule Belgo.Api do
  @moduledoc """
  What the API exposes, independent of its transport: `BelgoWeb.Api.Schema` (GraphQL)
  only maps requests onto these functions, so another transport (plain JSON) can reuse
  them as is.
  """

  alias Belgo.Inventory
  alias Belgo.Inventory.Device
  alias Belgo.Inventory.Interface
  alias Belgo.Search
  alias Belgo.WakeOnLan

  @search_limit 1_000

  @type wake_status :: :watching | :already_watching | :not_watched
  @type wake_error :: :device_not_found | :no_mac_address | :invalid_mac | :disabled | term()

  @doc """
  Lists the devices matching a search (`Belgo.Search`: name, hostname, MAC, IP, DNS
  names, tags…), best matches first; every device by name without search.
  """
  @spec devices(String.t() | nil) :: [Device.t()]
  def devices(search \\ nil) do
    snapshot = Inventory.snapshot()

    case String.trim(to_text(search)) do
      "" ->
        Enum.sort_by(snapshot.devices, &String.downcase(&1.name))

      query ->
        device_by_id = Map.new(snapshot.devices, &{&1.id, &1})

        snapshot
        |> Search.run(query, limit: @search_limit)
        |> Enum.filter(&(&1.type == :device))
        |> Enum.map(&Map.fetch!(device_by_id, &1.id))
    end
  end

  @doc """
  Sends a wake-on-LAN packet to the first interface of the device having a MAC
  address, the way the device page does (`Belgo.WakeOnLan.wake/4`). The device is then
  watched until it answers pings (`status`); the call does not wait for it.
  """
  @spec wake_device(String.t()) ::
          {:ok, %{device: Device.t(), status: wake_status()}} | {:error, wake_error()}
  def wake_device(device_id) do
    snapshot = Inventory.snapshot()

    with %Device{} = device <- Enum.find(snapshot.devices, &(&1.id == device_id)),
         %Interface{} = interface <- Enum.find(device.interfaces, &(&1.mac not in [nil, ""])),
         {:ok, status} <- WakeOnLan.wake(device, interface, snapshot.networks) do
      {:ok, %{device: device, status: status}}
    else
      nil -> {:error, wake_not_found(snapshot, device_id)}
      {:error, _reason} = error -> error
    end
  end

  @doc "Describes an API error for the clients."
  @spec format_error(wake_error()) :: String.t()
  def format_error(:device_not_found), do: "Device not found"
  def format_error(:no_mac_address), do: "The device has no interface with a MAC address"
  def format_error(:invalid_mac), do: "The MAC address of the interface is invalid"
  def format_error(:disabled), do: "Wake-on-LAN is disabled in the provider configuration"
  def format_error(:no_address), do: "No network address to send the packet to"
  def format_error(reason), do: "Wake-on-LAN failed: #{inspect(reason)}"

  # A device without any interface with a MAC (nil from `Enum.find`) is told apart
  # from an unknown one.
  defp wake_not_found(snapshot, device_id) do
    if Enum.any?(snapshot.devices, &(&1.id == device_id)),
      do: :no_mac_address,
      else: :device_not_found
  end

  defp to_text(value) when is_binary(value), do: value
  defp to_text(_value), do: ""
end
