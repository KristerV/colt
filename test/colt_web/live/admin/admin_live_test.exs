defmodule ColtWeb.AdminLiveTest do
  use ColtWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Colt.Accounts.User

  # The first seeded user is auto-promoted to admin (see first_admin_test).
  setup %{conn: conn} do
    Memoize.invalidate(ColtWeb.Admin.Summary)
    on_exit(fn -> Memoize.invalidate(ColtWeb.Admin.Summary) end)

    admin =
      User
      |> Ash.Changeset.for_create(:seed, %{email: "admin@example.com"}, authorize?: false)
      |> Ash.create!(authorize?: false)

    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(admin)

    conn =
      conn
      |> Phoenix.ConnTest.init_test_session(%{})
      |> Plug.Conn.put_session("user_token", token)

    %{conn: conn}
  end

  # Tiles load a few at a time, each finished one starting the next, so a single
  # render_async only sees the first batch.
  defp load_all(view, tries \\ 20) do
    html = render_async(view, 5_000)

    cond do
      not (html =~ "…") -> html
      tries > 0 -> load_all(view, tries - 1)
      true -> flunk("tiles never finished loading")
    end
  end

  defp growth_row(view), do: view |> element(~s|a[href="/admin/industries"]|) |> render()

  test "fills in every tile after the page is up", %{conn: conn} do
    html = conn |> get(~p"/admin") |> html_response(200)
    assert html =~ "…"

    {:ok, view, _html} = live(conn, ~p"/admin")

    # A dash would mean a tile crashed.
    refute load_all(view) =~ ">—<"
    for %{title: title} <- ColtWeb.Admin.Summary.tiles(), do: assert(render(view) =~ title)
    assert growth_row(view) =~ "no data"
  end

  test "stays up when the industry growth query fails", %{conn: conn} do
    # Rolled back with the sandbox transaction.
    Colt.Repo.query!("ALTER TABLE annual_reports RENAME TO annual_reports_gone")

    log =
      capture_log(fn ->
        {:ok, view, _html} = live(conn, ~p"/admin")
        load_all(view)

        assert growth_row(view) =~ "—"
        assert view |> element(~s|a[href="/admin/feedback"]|) |> render() =~ "0 open"
      end)

    assert log =~ "annual_reports"
  end
end
