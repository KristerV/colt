defmodule Colt.Resources.AnnualReport do
  use Ash.Resource,
    otp_app: :colt,
    domain: Colt.Domain,
    data_layer: AshPostgres.DataLayer

  alias Colt.Services.Admin.IndustryGrowth

  postgres do
    table "annual_reports"
    repo Colt.Repo

    references do
      reference :company, on_delete: :delete
    end
  end

  code_interface do
    define :upsert
    define :for_company, args: [:company_id]
    define :revenue_growth_totals
  end

  actions do
    defaults [:read]
    default_accept []

    read :for_company do
      argument :company_id, :uuid, allow_nil?: false
      filter expr(company_id == ^arg(:company_id))
      prepare build(sort: [year: :desc])
    end

    read :growth_cohort do
      description """
      One year's reports from the companies `/admin/industries` compares, across
      all markets. Same cohort rules as `Colt.Services.Admin.IndustryGrowth`.
      """

      argument :year, :integer, allow_nil?: false
      argument :base_year, :integer, allow_nil?: false
      argument :latest_year, :integer, allow_nil?: false
      argument :revenue_min, :decimal, allow_nil?: false
      argument :divisions, {:array, :string}, allow_nil?: false

      filter expr(
               year == ^arg(:year) and
                 string_length(company.industry_code) >= 4 and
                 fragment("LEFT(?, 2) = ANY(?)", company.industry_code, ^arg(:divisions)) and
                 exists(company.annual_reports, year == ^arg(:base_year) and revenue_eur > 0) and
                 exists(
                   company.annual_reports,
                   year == ^arg(:latest_year) and revenue_eur >= ^arg(:revenue_min)
                 )
             )
    end

    action :revenue_growth_totals, :map do
      description """
      Summed revenue of the growth cohort in both compared years, for the
      "Industry growth" tile on `/admin`. Equals the per-market totals on
      `/admin/industries` added up. Both sums are nil when the cohort is empty.
      Returns %{base_total: Decimal | nil, latest_total: Decimal | nil}.

      Sums through the repo because `Ash.sum` ignores timeouts, and this scans two
      years of filings: run it in the background, it may outlast the default 15s.
      """

      run fn _input, _context ->
        {base_year, latest_year} = IndustryGrowth.year_pair()

        with {:ok, base} <- cohort_revenue(base_year),
             {:ok, latest} <- cohort_revenue(latest_year) do
          {:ok, %{base_total: base, latest_total: latest}}
        end
      end
    end

    create :upsert do
      accept [:company_id, :year, :revenue_eur, :employees, :source]
      upsert? true
      upsert_identity :company_year
      upsert_fields [:revenue_eur, :employees, :source]
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :year, :integer, allow_nil?: false, public?: true
    attribute :revenue_eur, :decimal, public?: true
    attribute :employees, :integer, public?: true

    attribute :source, :atom,
      constraints: [
        one_of: [:rik, :prh_ixbrl, :brreg, :cvr, :ekrs, :rc, :sodra, :bolagsverket, :ur]
      ],
      default: :rik,
      allow_nil?: false,
      public?: true

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :company, Colt.Resources.Company, allow_nil?: false, public?: true
  end

  identities do
    identity :company_year, [:company_id, :year]
  end

  defp cohort_revenue(year) do
    {base_year, latest_year} = IndustryGrowth.year_pair()

    args = %{
      year: year,
      base_year: base_year,
      latest_year: latest_year,
      revenue_min: IndustryGrowth.min_revenue_eur(),
      divisions: IndustryGrowth.divisions()
    }

    with {:ok, query} <-
           __MODULE__
           |> Ash.Query.for_read(:growth_cohort, args)
           |> Ash.Query.data_layer_query() do
      {:ok, Colt.Repo.aggregate(query, :sum, :revenue_eur, timeout: 120_000)}
    end
  end
end
