class Avram::SchemaEnforcer::EnsureExistingTable < Avram::SchemaEnforcer::Validation
  @view : Bool

  def initialize(model_class)
    initialize(model_class, view: false)
  end

  def initialize(@model_class, @view)
  end

  def validate!
    if table_missing?
      best_match = Levenshtein::Finder.find table_name, candidate_names, tolerance: 2

      message = String.build do |string|
        string << model_class.name.colorize.bold << " wants to use the '"
        string << table_name.colorize.bold << "' " << kind << " but it is missing.\n"

        if best_match
          string << <<-TEXT

          If you meant for #{model_class.name.colorize.bold} to use the '#{best_match.colorize.yellow.bold}' #{kind}, try this...

            ▸ Change the #{kind} name in #{model_class.name.colorize.bold}:

                #{kind} :#{best_match.colorize.bold} do
                  # ..columns
                end

          TEXT
        end

        if @view
          string << <<-TEXT

          If you need to create the '#{table_name}' view...

            ▸ Generate a migration:

                lucky gen.migration Create#{Wordsmith::Inflector.pluralize(model_class.name)}

            ▸ Create the view in the migration:

                execute "CREATE VIEW #{table_name} AS ..."

          TEXT
        else
          string << <<-TEXT

          If you need to create the '#{table_name}' table...

            ▸ Generate a migration:

                lucky gen.migration Create#{Wordsmith::Inflector.pluralize(model_class.name)}

            ▸ Create the table in the migration:

                create table_for(#{model_class.name}) do/end

          TEXT
        end

        string << <<-TEXT

        Or, you can skip schema checks for this model:

            class #{model_class.name} < BaseModel
              # Great for models used in migrations, or for legacy schemas
              skip_schema_enforcer
            end


        TEXT
      end

      raise Avram::SchemaMismatchError.new(message)
    end
  end

  private def kind : String
    @view ? "view" : "table"
  end

  private def candidate_names : Array(String)
    return database_info.table_names unless @view

    database_info.table_infos.select(&.view?).map(&.table_name)
  end

  private def table_missing? : Bool
    !model_class.database_table_info
  end
end
