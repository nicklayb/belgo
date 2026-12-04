defmodule Belgo.TlsTest do
  # Changes the application environment (extra CA file) and captures error logs.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Belgo.Tls

  @moduletag :tmp_dir

  @rsa_key {:rsa, 2048, 65_537}
  @subject_alternative_name_id {2, 5, 29, 17}
  @server_hostname ~c"localhost"

  # A test PKI generated at runtime: a "Springfield" root CA signing a server
  # certificate for localhost.
  setup_all do
    subject_alternative_name =
      {:Extension, @subject_alternative_name_id, false, [dNSName: @server_hostname]}

    pki =
      :public_key.pkix_test_data(%{
        server_chain: %{
          root: [key: @rsa_key],
          intermediates: [],
          peer: [key: @rsa_key, extensions: [subject_alternative_name]]
        },
        client_chain: %{root: [key: @rsa_key], intermediates: [], peer: [key: @rsa_key]}
      })

    %{
      server_options: Keyword.take(pki.server_config, [:cert, :key]),
      certificate_authorities: Keyword.fetch!(pki.client_config, :cacerts)
    }
  end

  setup %{tmp_dir: tmp_dir} do
    previous = Application.get_env(:belgo, Tls)
    on_exit(fn -> Application.put_env(:belgo, Tls, previous) end)
    %{ca_file: Path.join(tmp_dir, "springfield-ca.pem")}
  end

  describe "decode_certificates/1" do
    test "decodes every certificate of a PEM document", %{certificate_authorities: authorities} do
      assert {:ok, ^authorities} = Tls.decode_certificates(pem(authorities))
    end

    test "ignores entries that are not certificates", %{certificate_authorities: authorities} do
      [authority | _others] = authorities
      private_key = {:RSAPrivateKey, "not-a-real-key", :not_encrypted}
      document = :public_key.pem_encode([private_key, {:Certificate, authority, :not_encrypted}])

      assert {:ok, [^authority]} = Tls.decode_certificates(document)
    end

    test "fails without certificate" do
      assert {:error, :no_certificates} = Tls.decode_certificates("Mmm... donuts")
      assert {:error, :no_certificates} = Tls.decode_certificates("")
    end
  end

  describe "transport_options/2" do
    test "skips verification when asked", %{ca_file: ca_file} do
      assert [verify: :verify_none] == Tls.transport_options(false, ca_file)
      assert [verify: :verify_none] == Tls.transport_options(false, nil)
    end

    test "leaves Mint's defaults without extra CA file" do
      assert [] == Tls.transport_options(true, nil)
      assert [] == Tls.transport_options(true, "")
    end

    test "trusts the system CAs and the extra ones", context do
      %{ca_file: ca_file, certificate_authorities: authorities} = context
      File.write!(ca_file, pem(authorities))

      assert [cacerts: certificates] = Tls.transport_options(true, ca_file)
      assert certificates == :public_key.cacerts_get() ++ authorities
    end

    test "picks up a changed file", context do
      %{ca_file: ca_file, certificate_authorities: [first_authority | _others] = authorities} =
        context

      File.write!(ca_file, pem([first_authority]))
      assert [cacerts: certificates] = Tls.transport_options(true, ca_file)
      assert List.last(certificates) == first_authority

      File.write!(ca_file, pem(authorities))
      assert [cacerts: certificates] = Tls.transport_options(true, ca_file)
      assert Enum.take(certificates, -length(authorities)) == authorities
    end

    test "falls back to the system CAs on an invalid file", %{ca_file: ca_file} do
      File.write!(ca_file, "Ay caramba, not a certificate")

      log = capture_log(fn -> assert [] == Tls.transport_options(true, ca_file) end)

      assert log =~ "[tls] extra CA file #{ca_file} ignored (no PEM certificate found)"
    end

    test "falls back to the system CAs on a missing file", %{ca_file: ca_file} do
      log = capture_log(fn -> assert [] == Tls.transport_options(true, ca_file) end)

      assert log =~ "[tls] extra CA file #{ca_file} ignored"
    end
  end

  describe "transport_options/1" do
    test "reads the configured extra CA file", context do
      %{ca_file: ca_file, certificate_authorities: authorities} = context
      File.write!(ca_file, pem(authorities))
      Application.put_env(:belgo, Tls, extra_ca_file: ca_file)

      assert [cacerts: certificates] = Tls.transport_options(true)
      assert Enum.take(certificates, -length(authorities)) == authorities
    end

    test "ignores an empty configured path" do
      Application.put_env(:belgo, Tls, extra_ca_file: "")

      assert nil == Tls.extra_ca_file()
      assert [] == Tls.transport_options(true)
    end
  end

  describe "HTTPS through Req" do
    setup %{server_options: server_options} do
      server =
        start_supervised!(
          {Bandit,
           plug: fn conn, _options -> Plug.Conn.send_resp(conn, 200, "Excellent") end,
           scheme: :https,
           port: 0,
           ip: :loopback,
           startup_log: false,
           thousand_island_options: [transport_options: server_options]}
        )

      {:ok, {_address, port}} = ThousandIsland.listener_info(server)
      %{port: port}
    end

    test "succeeds with the extra CA", context do
      %{ca_file: ca_file, certificate_authorities: authorities, port: port} = context
      File.write!(ca_file, pem(authorities))

      assert {:ok, %Req.Response{status: 200, body: "Excellent"}} =
               get("https://localhost:#{port}/", Tls.transport_options(true, ca_file))
    end

    test "fails without the extra CA", %{port: port} do
      capture_log(fn ->
        assert {:error, %Req.TransportError{reason: {:tls_alert, {:unknown_ca, _message}}}} =
                 get("https://localhost:#{port}/", Tls.transport_options(true, nil))
      end)
    end

    test "still checks the hostname", context do
      %{ca_file: ca_file, certificate_authorities: authorities, port: port} = context
      File.write!(ca_file, pem(authorities))

      capture_log(fn ->
        assert {:error, %Req.TransportError{reason: {:tls_alert, {:handshake_failure, message}}}} =
                 get("https://127.0.0.1:#{port}/", Tls.transport_options(true, ca_file))

        assert to_string(message) =~ "hostname_check_failed"
      end)
    end
  end

  defp pem(certificates),
    do: :public_key.pem_encode(Enum.map(certificates, &{:Certificate, &1, :not_encrypted}))

  defp get(url, transport_options),
    do: Req.get(url, retry: false, connect_options: [transport_opts: transport_options])
end
