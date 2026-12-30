defmodule BelgoWeb.Api.Schema do
  @moduledoc """
  GraphQL schema, served at `/graphql` (`BelgoWeb.Plugs.ApiKey` authenticates). Only an
  entry point: every field delegates to `Belgo.Api`, which holds the logic.
  """

  use Absinthe.Schema

  alias Belgo.Api

  enum :wake_status do
    description("What happens after the packet is sent.")
    value(:watching, description: "The device is watched until it answers pings.")
    value(:already_watching, description: "A watch was already running.")
    value(:not_watched, description: "The device has no address to ping.")
  end

  object :interface do
    field :name, :string
    field :mac, :string
    field :ip, :string
    field :dns_names, non_null(list_of(non_null(:string)))
  end

  object :device do
    field :id, non_null(:id)
    field :name, non_null(:string)

    field :hostname, :string,
      resolve: fn device, _arguments, _resolution ->
        {:ok, Belgo.Inventory.Device.hostname(device)}
      end

    field :kind, non_null(:string),
      resolve: fn device, _arguments, _resolution ->
        {:ok, Atom.to_string(device.kind)}
      end

    field :critical, non_null(:boolean)
    field :tags, non_null(list_of(non_null(:string)))
    field :interfaces, non_null(list_of(non_null(:interface)))
  end

  object :wake_result do
    field :device, non_null(:device)
    field :status, non_null(:wake_status)
  end

  query do
    field :devices, non_null(list_of(non_null(:device))) do
      description("Devices matching the search (every device without search).")
      arg(:search, :string)

      resolve(fn _parent, arguments, _resolution ->
        {:ok, Api.devices(Map.get(arguments, :search))}
      end)
    end
  end

  mutation do
    field :wake_on_lan, non_null(:wake_result) do
      description("Sends a wake-on-LAN packet to the device.")
      arg(:device_id, non_null(:string))

      resolve(fn _parent, %{device_id: device_id}, _resolution ->
        case Api.wake_device(device_id) do
          {:ok, result} ->
            {:ok, result}

          {:error, reason} ->
            {:error, message: Api.format_error(reason), extensions: %{code: error_code(reason)}}
        end
      end)
    end
  end

  defp error_code(reason) when is_atom(reason), do: String.upcase(Atom.to_string(reason))
  defp error_code(_reason), do: "WAKE_FAILED"
end
