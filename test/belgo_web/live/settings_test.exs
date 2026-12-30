defmodule BelgoWeb.SettingsTest do
  use BelgoWeb.ConnCase

  alias Belgo.Api.KeyStore

  test "the user button leads to the settings and the language follows the browser", %{
    conn: conn
  } do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, ~s(a[data-user-settings][href="/settings"]))

    french = put_req_header(conn, "accept-language", "fr-CA,fr;q=0.9,en;q=0.5")
    html = html_response(get(french, ~p"/settings"), 200)
    assert html =~ ~s(<html lang="fr")
    assert html =~ "Paramètres"
    assert html =~ ~s(id="locale-setting")
  end

  test "the stored choice (cookie) beats the browser", %{conn: conn} do
    html =
      conn
      |> put_req_header("accept-language", "fr")
      |> put_req_cookie("belgo_locale", "en")
      |> get(~p"/settings")
      |> html_response(200)

    assert html =~ ~s(<html lang="en")
    assert html =~ "Settings"
  end

  test "the inventory files are reloaded from the settings", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    render_click(element(view, "#inventory-files button", "Reload files"))
    assert render(view) =~ "Inventory reloaded from disk."

    {:ok, _view, html} = live(conn, ~p"/")
    refute html =~ "Reload files"
  end

  test "API keys are generated (shown once), listed and revoked", %{conn: conn} do
    on_exit(fn -> KeyStore.revoke("marge_app") end)
    {:ok, view, _html} = live(conn, ~p"/settings")

    render_submit(form(view, "#api-key-form", api_key: %{name: "marge_app"}))

    secret = secret_text(render(element(view, "#generated-api-key-secret")))
    assert {:ok, "marge_app"} == KeyStore.authenticate(secret)
    assert has_element?(view, "#api-key-list", "marge_app")

    directory = Application.fetch_env!(:belgo, Belgo.Api)[:directory]
    refute File.read!(Path.join(directory, "api.yaml")) =~ secret

    render_click(element(view, "button", "Done"))
    refute has_element?(view, "#generated-api-key")

    render_click(element(view, "#api-key-list button", "Revoke"))
    refute has_element?(view, "#api-key-list")
    assert :error == KeyStore.authenticate(secret)
  end

  test "an invalid key name is refused", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    render_submit(form(view, "#api-key-form", api_key: %{name: "Marge Simpson"}))
    assert render(view) =~ "A key name uses lowercase letters"
  end

  defp secret_text(html) do
    fragment = LazyHTML.from_fragment(html)
    String.trim(LazyHTML.text(fragment))
  end

  test "git versioning shows as disabled without git in config.yaml", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    assert render_async(view) =~ "Disabled: add a git key to config.yaml"
    refute has_element?(view, "#git-commit")
  end
end
