defmodule BelgoWeb.Settings.Live do
  @moduledoc """
  Settings: the interface language, kept in the browser (automatic = the browser's;
  the `LocaleSetting` hook stores the choice in localStorage and the `belgo_locale`
  cookie, then reloads the page in that language), and the reload of the inventory
  files after hand edits, and the git versioning of the data directory
  (`Belgo.Versioning.Status`, read in the background since it asks the remote):
  uncommitted changes with a commit button, and a push button, each disabled when
  there is nothing to do. Results come back on the `versioning` topic.
  """

  use BelgoWeb, :live_view

  alias Belgo.Api.KeyStore
  alias Belgo.Inventory
  alias Belgo.Versioning.Server, as: VersioningServer
  alias Belgo.Versioning.Status, as: VersioningStatus

  @listed_changes 10

  @impl Phoenix.LiveView
  def mount(_params, _session, socket) do
    if connected?(socket),
      do: Phoenix.PubSub.subscribe(Belgo.PubSub, VersioningServer.topic())

    {:ok,
     socket
     |> assign(:page_title, gettext("Settings"))
     |> assign(:git_status, nil)
     |> assign(:pushing?, false)
     |> assign(:generated_key, nil)
     |> assign(:api_key_form, api_key_form())
     |> assign_api_keys()
     |> refresh_git_status()}
  end

  defp api_key_form, do: to_form(%{"name" => ""}, as: :api_key)

  defp assign_api_keys(socket), do: assign(socket, :api_key_names, KeyStore.names())

  @impl Phoenix.LiveView
  def handle_async(:git_status, {:ok, status}, socket),
    do: {:noreply, assign(socket, :git_status, status)}

  def handle_async(:git_status, {:exit, reason}, socket),
    do:
      {:noreply,
       assign(socket, :git_status, %VersioningStatus{enabled?: true, error: inspect(reason)})}

  @impl Phoenix.LiveView
  def handle_info({:versioning_committed, _result}, socket),
    do: {:noreply, refresh_git_status(socket)}

  def handle_info({:versioning_pushed, result}, socket) do
    {:noreply,
     socket
     |> assign(:pushing?, false)
     |> put_push_flash(result)
     |> refresh_git_status()}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl Phoenix.LiveView
  def handle_event("git-refresh", _params, socket), do: {:noreply, refresh_git_status(socket)}

  def handle_event("git-commit", _params, socket) do
    socket =
      case VersioningServer.commit_now() do
        {:ok, []} ->
          put_flash(socket, :info, gettext("Nothing to commit."))

        {:ok, paths} ->
          put_flash(socket, :info, gettext("Committed: %{paths}.", paths: Enum.join(paths, ", ")))

        {:error, message} ->
          put_flash(socket, :error, gettext("Commit failed: %{message}", message: message))

        :disabled ->
          put_flash(socket, :error, gettext("Git versioning is disabled."))
      end

    {:noreply, refresh_git_status(socket)}
  end

  def handle_event("git-push", _params, socket) do
    VersioningServer.push()
    {:noreply, assign(socket, :pushing?, true)}
  end

  def handle_event("reload", _params, socket) do
    api_result = KeyStore.reload()
    socket = assign_api_keys(socket)

    case {Inventory.reload(), api_result} do
      {:ok, :ok} ->
        {:noreply, put_flash(socket, :info, gettext("Inventory reloaded from disk."))}

      {inventory_result, api_result} ->
        messages = reload_errors(inventory_result) ++ reload_errors(api_result)
        message = Enum.join([gettext("The files are invalid, nothing changed:") | messages], "\n")
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("api-key-generate", %{"api_key" => %{"name" => name}}, socket) do
    name = String.trim(name)

    case KeyStore.generate(name) do
      {:ok, secret} ->
        {:noreply,
         socket
         |> assign(:generated_key, %{name: name, secret: secret})
         |> assign(:api_key_form, api_key_form())
         |> assign_api_keys()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, api_key_error(reason))}
    end
  end

  def handle_event("api-key-revoke", %{"name" => name}, socket) do
    socket =
      case KeyStore.revoke(name) do
        :ok -> put_flash(socket, :info, gettext("API key %{name} revoked.", name: name))
        {:error, reason} -> put_flash(socket, :error, api_key_error(reason))
      end

    socket = assign(socket, :generated_key, nil)
    {:noreply, assign_api_keys(socket)}
  end

  def handle_event("api-key-dismiss", _params, socket),
    do: {:noreply, assign(socket, :generated_key, nil)}

  defp reload_errors(:ok), do: []
  defp reload_errors({:error, {:invalid_inventory, messages}}), do: messages
  defp reload_errors({:error, messages}) when is_list(messages), do: messages

  defp api_key_error(:invalid_name),
    do: gettext("A key name uses lowercase letters, digits, - and _ (64 at most).")

  defp api_key_error(:name_taken), do: gettext("A key with this name exists already.")
  defp api_key_error(:not_found), do: gettext("This API key does not exist.")

  defp api_key_error({:file, messages}),
    do: Enum.join([gettext("api.yaml is invalid:") | messages], "\n")

  defp api_key_error(reason), do: gettext("Failed: %{reason}", reason: inspect(reason))

  @impl Phoenix.LiveView
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      current_path={@current_path}
      navigation_badges={@navigation_badges}
    >
      <.page_header title={gettext("Settings")} />

      <div class="max-w-xl space-y-6">
        <.card title={gettext("Language")}>
          <label for="locale-setting" class="mb-1 block text-sm font-medium">
            {gettext("Interface language")}
          </label>
          <select
            id="locale-setting"
            phx-hook="LocaleSetting"
            phx-update="ignore"
            data-current={@locale}
            class="block w-full rounded-md border-0 bg-surface px-3 py-2 text-sm ring-1 ring-border ring-inset"
          >
            <option value="">{gettext("Automatic (browser language)")}</option>
            <option value="en" lang="en">English</option>
            <option value="fr" lang="fr">Français</option>
          </select>
          <p class="mt-2 text-xs text-muted">
            {gettext("Now: %{language}.", language: language_name(@locale))}
            {gettext("Saved in this browser.")}
          </p>
        </.card>

        <.git_card status={@git_status} pushing?={@pushing?} />

        <.card title={gettext("API keys")} id="api-keys">
          <p class="text-sm text-muted">
            {gettext(
              "Keys authenticate requests to /graphql (Authorization: Bearer <key>). Only their hash is stored in api.yaml; a key is shown once."
            )}
          </p>
          <div
            :if={@generated_key}
            id="generated-api-key"
            class="mt-3 space-y-2 rounded-md bg-surface-muted p-3 text-sm"
          >
            <p class="font-medium">
              {gettext("Key %{name}: copy it now, it will not be shown again.",
                name: @generated_key.name
              )}
            </p>
            <p class="flex items-center gap-2">
              <code id="generated-api-key-secret" class="font-mono text-xs break-all">
                {@generated_key.secret}
              </code>
              <.copy_button id="copy-api-key" text={@generated_key.secret} />
            </p>
            <Form.button size={:small} variant={:ghost} phx-click="api-key-dismiss">
              {gettext("Done")}
            </Form.button>
          </div>
          <ul :if={@api_key_names != []} id="api-key-list" class="mt-3 divide-y divide-border text-sm">
            <li :for={name <- @api_key_names} class="flex items-center justify-between py-2">
              <span class="font-mono">{name}</span>
              <Form.button
                size={:small}
                variant={:ghost}
                phx-click="api-key-revoke"
                phx-value-name={name}
                data-confirm={gettext("Revoke the key %{name}?", name: name)}
              >
                {gettext("Revoke")}
              </Form.button>
            </li>
          </ul>
          <p :if={@api_key_names == []} class="mt-3 text-sm text-muted">
            {gettext("No API key.")}
          </p>
          <.form
            for={@api_key_form}
            id="api-key-form"
            phx-submit="api-key-generate"
            class="mt-3 space-y-3"
          >
            <Form.input field={@api_key_form[:name]} label={gettext("Key name")} />
            <Form.button type="submit">
              <.icon name="hero-key-mini" class="size-4" /> {gettext("Generate")}
            </Form.button>
          </.form>
        </.card>

        <.card title={gettext("Inventory files")} id="inventory-files">
          <p class="text-sm text-muted">
            {gettext(
              "After editing the inventory files by hand, re-read them: invalid files change nothing."
            )}
          </p>
          <Form.button phx-click="reload" class="mt-3">
            <.icon name="hero-arrow-path-mini" class="size-4" /> {gettext("Reload files")}
          </Form.button>
        </.card>
      </div>
    </Layouts.app>
    """
  end

  # Read in a task: `ls-remote` may wait on the network.
  defp refresh_git_status(socket) do
    if connected?(socket) and Process.whereis(VersioningServer) do
      start_async(socket, :git_status, fn ->
        VersioningStatus.current(VersioningServer.info().directory)
      end)
    else
      socket
    end
  end

  defp put_push_flash(socket, {:ok, sha}),
    do: put_flash(socket, :info, gettext("Pushed %{commit}.", commit: sha))

  defp put_push_flash(socket, :up_to_date),
    do: put_flash(socket, :info, gettext("The remote is up to date."))

  defp put_push_flash(socket, {:error, message}),
    do: put_flash(socket, :error, gettext("Push failed: %{message}", message: message))

  attr(:status, VersioningStatus, default: nil)
  attr(:pushing?, :boolean, required: true)

  defp git_card(assigns) do
    assigns = assign(assigns, :listed_changes, @listed_changes)

    ~H"""
    <.card title={gettext("Git versioning")} id="git-versioning">
      <:actions>
        <Form.button
          size={:small}
          variant={:ghost}
          phx-click="git-refresh"
          title={gettext("Check again")}
        >
          <.icon name="hero-arrow-path-mini" class="size-4" />
          <span class="sr-only">{gettext("Check again")}</span>
        </Form.button>
      </:actions>
      <p :if={@status == nil} class="text-sm text-muted">{gettext("Checking…")}</p>
      <p :if={@status && !@status.enabled?} class="text-sm text-muted">
        {gettext("Disabled: add a git key to config.yaml to version the inventory files.")}
      </p>
      <div :if={@status && @status.enabled?} class="space-y-3 text-sm">
        <p :if={@status.error} class="font-mono text-xs break-all text-danger">{@status.error}</p>
        <p :if={!@status.repository?} class="text-muted">
          {gettext("The repository is created on the first commit.")}
        </p>
        <p :if={@status.last_commit} id="git-last-commit">
          <span class="text-muted">{gettext("Last commit:")}</span>
          <span class="font-mono">{@status.last_commit.sha}</span> {@status.last_commit.subject}
        </p>
        <div id="git-changes">
          <p :if={@status.changes == []} class="text-muted">{gettext("No uncommitted change.")}</p>
          <p :if={@status.changes != []} class="font-medium text-warning">
            {ngettext("1 uncommitted change", "%{count} uncommitted changes", length(@status.changes))}
          </p>
          <ul :if={@status.changes != []} class="mt-1 font-mono text-xs text-muted">
            <li :for={path <- Enum.take(@status.changes, @listed_changes)}>{path}</li>
            <li :if={length(@status.changes) > @listed_changes}>…</li>
          </ul>
        </div>
        <p id="git-remote" class="text-muted">
          <%= cond do %>
            <% @status.remote == nil -> %>
              {gettext("No remote configured (git.remote): nothing is pushed.")}
            <% @status.to_push? and @status.ahead -> %>
              {ngettext(
                "1 commit to push to %{remote}",
                "%{count} commits to push to %{remote}",
                @status.ahead,
                remote: @status.remote
              )}
            <% @status.to_push? -> %>
              {gettext("Commits to push to %{remote}.", remote: @status.remote)}
            <% true -> %>
              {gettext("%{remote} is up to date.", remote: @status.remote)}
          <% end %>
        </p>
        <div class="flex flex-wrap gap-2">
          <Form.button id="git-commit" phx-click="git-commit" disabled={@status.changes == []}>
            <.icon name="hero-check-mini" class="size-4" /> {gettext("Commit")}
          </Form.button>
          <Form.button
            id="git-push"
            phx-click="git-push"
            disabled={@pushing? or not @status.to_push?}
          >
            <.icon name="hero-arrow-up-tray-mini" class="size-4" />
            {if @pushing?, do: gettext("Pushing…"), else: gettext("Push")}
          </Form.button>
        </div>
      </div>
    </.card>
    """
  end

  defp language_name("fr"), do: "Français"
  defp language_name(_english), do: "English"
end
