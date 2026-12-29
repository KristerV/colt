defmodule Colt.Resources.AnnualReportGrowthTest do
  use Colt.DataCase, async: false

  alias Colt.Resources.{AnnualReport, Company}
  alias Colt.Services.Admin.IndustryGrowth

  defp seed(market, code, base, latest) do
    {base_year, latest_year} = IndustryGrowth.year_pair()

    company =
      Company.upsert_full!(
        %{
          registry_code: "c#{System.unique_integer([:positive])}",
          market: market,
          name: "co",
          status: :registered,
          industry_code: code
        },
        authorize?: false
      )

    for {year, revenue} <- [{base_year, base}, {latest_year, latest}], revenue do
      AnnualReport.upsert!(
        %{company_id: company.id, year: year, revenue_eur: revenue, source: :rik},
        authorize?: false
      )
    end
  end

  test "equals the industries page's market totals, summed" do
    seed(:ee, "6210", 1_000_000, 2_000_000)
    seed(:ee, "1011", 3_000_000, 2_500_000)
    seed(:fi, "6210", 1_000_000, 5_000_000)

    # None of these belong to the cohort.
    seed(:ee, "6210", nil, 90_000_000)
    seed(:ee, "6210", 90_000_000, nil)
    seed(:ee, "6210", 0, 90_000_000)
    seed(:ee, "6210", 90_000_000, IndustryGrowth.min_revenue_eur() - 1)
    seed(:ee, "62", 1_000_000, 90_000_000)
    seed(:ee, "0099", 1_000_000, 90_000_000)
    seed(:ee, nil, 1_000_000, 90_000_000)

    %{base_total: base, latest_total: latest} = AnnualReport.revenue_growth_totals!()
    assert Decimal.equal?(base, 5_000_000)
    assert Decimal.equal?(latest, 9_500_000)

    totals =
      Colt.Markets.atoms()
      |> Enum.map(&IndustryGrowth.load(&1).market_total)
      |> Enum.reject(&is_nil/1)

    sum = fn key -> Enum.reduce(totals, Decimal.new(0), &Decimal.add(&2, Map.fetch!(&1, key))) end
    assert Decimal.equal?(base, sum.(:base_total))
    assert Decimal.equal?(latest, sum.(:latest_total))
  end

  test "is nil when no company qualifies" do
    assert AnnualReport.revenue_growth_totals!() == %{base_total: nil, latest_total: nil}
  end
end
