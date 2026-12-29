defmodule ColtWeb.Admin.SummaryHook do
  @moduledoc """
  Loads the admin index's tiles in the background, a few at a time, filling each
  in as it arrives.
  """
  import Phoenix.Component, only: [assign: 3, update: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, start_async: 3]

  alias ColtWeb.Admin.Summary

  # Well under the DB pool size, which email sending shares.
  @max_concurrency 4

  def on_mount(:default, _params, _session, socket) do
    tiles = Summary.tiles()

    socket =
      socket
      |> assign(:admin_tiles, tiles)
      |> assign(:admin_tile_queue, Enum.map(tiles, & &1.path))
      |> assign(:admin_current_path, nil)
      |> attach_hook(:admin_summary_path, :handle_params, &handle_path/3)
      |> attach_hook(:admin_summary_tiles, :handle_async, &handle_tile/3)

    if connected?(socket) do
      {:cont, Enum.reduce(1..@max_concurrency, socket, fn _, acc -> load_next(acc) end)}
    else
      {:cont, socket}
    end
  end

  defp load_next(%{assigns: %{admin_tile_queue: []}} = socket), do: socket

  defp load_next(%{assigns: %{admin_tile_queue: [path | rest]}} = socket) do
    socket
    |> assign(:admin_tile_queue, rest)
    |> start_async({:admin_tile, path}, fn -> Summary.load(path) end)
  end

  defp handle_tile({:admin_tile, path}, {:ok, loaded}, socket),
    do: {:halt, socket |> put_tile(path, loaded) |> load_next()}

  # The crashed task logs its own stacktrace.
  defp handle_tile({:admin_tile, path}, {:exit, _reason}, socket),
    do: {:halt, socket |> put_tile(path, :failed) |> load_next()}

  defp handle_tile(_name, _result, socket), do: {:cont, socket}

  defp put_tile(socket, path, loaded),
    do: update(socket, :admin_tiles, &Summary.put_tile(&1, path, loaded))

  defp handle_path(_params, uri, socket) do
    path = uri |> URI.parse() |> Map.get(:path)
    {:cont, assign(socket, :admin_current_path, path)}
  end
end
