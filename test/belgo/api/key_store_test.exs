defmodule Belgo.Api.KeyStoreTest do
  use ExUnit.Case, async: true

  alias Belgo.Api.Key
  alias Belgo.Api.KeyFile
  alias Belgo.Api.KeyStore

  @moduletag :tmp_dir
  @moduletag :capture_log

  defp start_store(directory) do
    start_supervised!({KeyStore, directory: directory, name: nil})
  end

  test "keys are random, prefixed and compared through their hash" do
    key = Key.generate()
    assert "belgo_" <> _secret = key
    refute key == Key.generate()
    assert Key.matches?(key, Key.hash(key))
    refute Key.matches?("belgo_other", Key.hash(key))
    refute Key.matches?(key, nil)
  end

  test "key names are lowercase slugs" do
    assert Key.valid_name?("app_one")
    assert Key.valid_name?("second-app")
    refute Key.valid_name?("Bart Simpson")
    refute Key.valid_name?("")
    refute Key.valid_name?(nil)
  end

  test "reads the hashes of api.yaml and authenticates by key", %{tmp_dir: directory} do
    File.write!(
      KeyFile.path(directory),
      """
      api_keys:
        homer_app: "#{Key.hash("homer-secret")}"
        marge_app: "#{Key.hash("marge-secret")}"
      """
    )

    store = start_store(directory)

    assert ["homer_app", "marge_app"] == KeyStore.names(store)
    assert {:ok, "marge_app"} == KeyStore.authenticate("marge-secret", store)
    assert :error == KeyStore.authenticate("lisa-secret", store)
    assert :error == KeyStore.authenticate("", store)
  end

  test "a missing file means no key", %{tmp_dir: directory} do
    store = start_store(directory)
    assert [] == KeyStore.names(store)
    assert :error == KeyStore.authenticate("anything", store)
  end

  test "the file is only read at boot and on reload", %{tmp_dir: directory} do
    store = start_store(directory)
    :ok = KeyFile.write(directory, %{"bart_app" => Key.hash("bart-secret")})

    assert :error == KeyStore.authenticate("bart-secret", store)
    assert :ok == KeyStore.reload(store)
    assert {:ok, "bart_app"} == KeyStore.authenticate("bart-secret", store)
  end

  test "an invalid file keeps the loaded keys on reload", %{tmp_dir: directory} do
    :ok = KeyFile.write(directory, %{"bart_app" => Key.hash("bart-secret")})
    store = start_store(directory)

    File.write!(KeyFile.path(directory), "api_keys:\n  Bad Name: abc\n")

    assert {:error, [message]} = KeyStore.reload(store)
    assert message =~ "Bad Name"
    assert {:ok, "bart_app"} == KeyStore.authenticate("bart-secret", store)
  end

  test "generating stores only the hash, and keeps hand edits waiting for a reload", %{
    tmp_dir: directory
  } do
    store = start_store(directory)
    :ok = KeyFile.write(directory, %{"lisa_app" => Key.hash("lisa-secret")})

    assert {:ok, secret} = KeyStore.generate("maggie_app", store)
    assert {:ok, "maggie_app"} == KeyStore.authenticate(secret, store)

    content = File.read!(KeyFile.path(directory))
    assert content =~ Key.hash(secret)
    refute content =~ secret
    assert content =~ "lisa_app"

    assert :error == KeyStore.authenticate("lisa-secret", store)
    :ok = KeyStore.reload(store)
    assert {:ok, "lisa_app"} == KeyStore.authenticate("lisa-secret", store)
  end

  test "refuses invalid and taken names", %{tmp_dir: directory} do
    store = start_store(directory)

    assert {:error, :invalid_name} == KeyStore.generate("Bart Simpson", store)
    assert {:ok, _secret} = KeyStore.generate("bart_app", store)
    assert {:error, :name_taken} == KeyStore.generate("bart_app", store)
  end

  test "revoking removes the key from the file and the memory", %{tmp_dir: directory} do
    store = start_store(directory)
    {:ok, secret} = KeyStore.generate("bart_app", store)

    assert :ok == KeyStore.revoke("bart_app", store)
    assert :error == KeyStore.authenticate(secret, store)
    assert {:ok, %{}} == KeyFile.read(directory)
    assert {:error, :not_found} == KeyStore.revoke("bart_app", store)
  end
end
