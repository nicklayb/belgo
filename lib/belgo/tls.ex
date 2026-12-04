defmodule Belgo.Tls do
  @moduledoc """
  Transport options for outgoing HTTPS (Mint `transport_opts`, used through Req by
  the providers).

  When the certificate is verified and an extra CA file is configured
  (`BELGO_EXTRA_CA_FILE`, a PEM holding one or more certificates, e.g. a homelab
  root CA), the system CAs and the file's certificates are both trusted. Without a
  file, Mint's defaults apply (system CAs, hostname check, SNI): Mint only fills
  `cacerts` when absent and keeps adding its hostname check and partial chain.

  A missing, unreadable or invalid file is logged once (per file version) and the
  system CAs are used alone. Decoded files are cached in `:persistent_term`, keyed
  by path, modification time and size, so an updated file is picked up.
  """

  require Logger

  @verify_none [verify: :verify_none]
  @system_defaults []
  @cache_key __MODULE__

  @doc """
  Transport options for a connection verifying the certificate or not, with the
  configured extra CA file (`config :belgo, Belgo.Tls, extra_ca_file:`).
  """
  @spec transport_options(boolean()) :: keyword()
  def transport_options(verify_tls?), do: transport_options(verify_tls?, extra_ca_file())

  @doc """
  Transport options for a connection verifying the certificate or not, trusting the
  given extra CA file (`nil` or `""` = system CAs only) besides the system CAs.
  """
  @spec transport_options(boolean(), String.t() | nil) :: keyword()
  def transport_options(false = _verify_tls?, _extra_ca_file), do: @verify_none
  def transport_options(true = _verify_tls?, nil), do: @system_defaults
  def transport_options(true = _verify_tls?, ""), do: @system_defaults

  def transport_options(true = _verify_tls?, extra_ca_file) do
    case cached_certificates(extra_ca_file) do
      [] -> @system_defaults
      certificates -> [cacerts: system_certificates() ++ certificates]
    end
  end

  @doc "Configured extra CA file, `nil` when none."
  @spec extra_ca_file() :: String.t() | nil
  def extra_ca_file do
    case Application.get_env(:belgo, __MODULE__, [])[:extra_ca_file] do
      "" -> nil
      path -> path
    end
  end

  @doc """
  Decodes the certificates of a PEM document into DER binaries (other PEM entries,
  such as keys, are ignored). Fails when the document holds no certificate.
  """
  @spec decode_certificates(binary()) :: {:ok, [binary()]} | {:error, :no_certificates}
  def decode_certificates(pem) when is_binary(pem) do
    certificates =
      for {:Certificate, der, :not_encrypted} <- safe_pem_decode(pem), do: der

    if certificates == [], do: {:error, :no_certificates}, else: {:ok, certificates}
  end

  @doc "Reads and decodes a PEM file of certificates (see `decode_certificates/1`)."
  @spec read_certificates(String.t()) ::
          {:ok, [binary()]} | {:error, :no_certificates | File.posix()}
  def read_certificates(path) do
    with {:ok, pem} <- File.read(path), do: decode_certificates(pem)
  end

  defp safe_pem_decode(pem) do
    :public_key.pem_decode(pem)
  rescue
    _error -> []
  end

  defp cached_certificates(path) do
    key = {@cache_key, path, file_version(path)}

    case :persistent_term.get(key, :missing) do
      :missing ->
        certificates = load_certificates(path)
        :persistent_term.put(key, certificates)
        certificates

      certificates ->
        certificates
    end
  end

  defp file_version(path) do
    case File.stat(path, time: :posix) do
      {:ok, %File.Stat{mtime: modified_at, size: size}} -> {modified_at, size}
      {:error, reason} -> {:error, reason}
    end
  end

  defp load_certificates(path) do
    case read_certificates(path) do
      {:ok, certificates} ->
        Logger.info("[tls] trusting #{length(certificates)} extra CA certificate(s) from #{path}")
        certificates

      {:error, reason} ->
        Logger.error(
          "[tls] extra CA file #{path} ignored (#{format_reason(reason)}), using the system CAs only"
        )

        []
    end
  end

  defp format_reason(:no_certificates), do: "no PEM certificate found"
  defp format_reason(reason), do: to_string(:file.format_error(reason))

  defp system_certificates do
    :public_key.cacerts_get()
  rescue
    error ->
      Logger.error("[tls] system CA certificates unavailable: #{Exception.message(error)}")
      []
  end
end
