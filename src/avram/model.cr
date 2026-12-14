require "db"
require "levenshtein"
require "./schema_enforcer"
require "./polymorphic"

abstract class Avram::Model
  include Avram::Associations
  include Avram::Polymorphic
  include Avram::SchemaEnforcer

  macro inherited
    COLUMNS      = [] of Nil # types are not checked in macros
    ASSOCIATIONS = [] of Nil # types are not checked in macros
    include LuckyCache::Cacheable
    include DB::Serializable
  end

  def self.primary_key_name : Symbol?
    nil
  end

  # TODO: Ideally this should be a compile-time raise, but something is calling this when it shouldn't
  def self.database
    raise <<-ERROR
    The class method `database` must be defined on #{name}, the BaseModel,
    or defined as separate `read_database` and `write_database` class methods.

    Example:
      def self.database : Avram::Database.class
        AppDatabase
      end

    Or separated as:
      def self.read_database : Avram::Database.class
        ReadDatabase
      end

      def self.write_database : Avram::Database.class
        WriteDatabase
      end
    ERROR
  end

  def self.read_database : Avram::Database.class
    database
  end

  def self.write_database : Avram::Database.class
    database
  end

  def self.database_table_info : Avram::Database::TableInfo?
    read_database.database_info.table(table_name.to_s)
  end

  def model_name : String
    self.class.name
  end

  # Refer to `PrimaryKeyMethods#reload`
  def reload : self
    {% raise "Unable to call Avram::Model#reload on #{@type.name} because it does not have a primary key. Add a primary key or define your own `reload` method." %}
  end

  # Refer to `PrimaryKeyMethods#reload`
  def reload(&) : self
    {% raise "Unable to call Avram::Model#reload on #{@type.name} because it does not have a primary key. Add a primary key or define your own `reload` method." %}
  end

  # Refer to `PrimaryKeyMethods#to_param`
  def to_param : String
    {% raise "Unable to call Avram::Model#to_param on #{@type.name} because it does not have a primary key. Add a primary key or define your own `to_param` method." %}
  end

  # Refer to `PrimaryKeyMethods#delete`
  def delete
    {% raise "Unable to call Avram::Model#delete on #{@type.name} because it does not have a primary key. Add a primary key or define your own `delete` method." %}
  end

  macro table(table_name = nil)
    default_columns

    {{ yield }}

    validate_columns("table")
    validate_primary_key

    {% if table_name %}
    class_getter table_name : String = {{ table_name.id.stringify }}
    {% else %}
    class_getter table_name : String = Avram::TableFor.table_for({{ @type.id }})
    {% end %}
    setup(Avram::Model.setup_initialize)
    setup(Avram::Model.setup_getters)
    setup(Avram::Model.setup_column_info_methods)
    setup(Avram::Model.setup_association_queries)
    setup(Avram::Model.setup_table_schema_enforcer_validations)
    setup(Avram::BaseQueryTemplate.setup)
    setup(Avram::SaveOperationTemplate.setup)
    setup(Avram::DeleteOperationTemplate.setup)
    setup(Avram::SchemaEnforcer.setup)
  end

  macro view(view_name = nil, materialized = false)
    {{ yield }}

    validate_columns("view")
    {% if view_name %}
      class_getter table_name : String = {{ view_name.id.stringify }}
    {% else %}
      class_getter table_name : String = Avram::TableFor.table_for({{ @type.id }})
    {% end %}
    setup(Avram::Model.setup_initialize)
    setup(Avram::Model.setup_getters)
    setup(Avram::Model.setup_column_info_methods)
    setup(Avram::Model.setup_association_queries)
    setup(Avram::Model.setup_view_schema_enforcer_validations)
    setup(Avram::BaseQueryTemplate.setup, materialized_view: {{ materialized }})
    setup(Avram::SchemaEnforcer.setup)

    # Reuses a query, selecting only the columns declared by this view model.
    #
    # The source and target must use the same table and read database class.
    # Conditions, joins, ordering, and pagination are preserved without changing
    # the source query. Source preloads are not copied; add preloads to the
    # returned query instead. This does not run a database query.
    #
    # ```
    # class UserName < BaseModel
    #   view :users do
    #     column id : Int64
    #     column name : String
    #   end
    # end
    #
    # users = UserQuery.new.age.gte(18).name.asc_order.limit(20)
    # names = UserName.from_query(source: users).results
    # ```
    def self.from_query(*, source : Avram::Queryable(T)) : BaseQuery forall T
      unless source.query.table == table_name
        raise ArgumentError.new("Source query and target model must use the same table")
      end

      unless source.read_database == read_database
        raise ArgumentError.new("Source query and target model must use the same read database class")
      end

      BaseQuery.new_with_existing_query(
        source.query.clone.select(column_names)
      )
    end
  end

  macro primary_key(type_declaration)
    PRIMARY_KEY_TYPE = {{ type_declaration.type }}
    PRIMARY_KEY_NAME = {{ type_declaration.var.symbolize }}
    column {{ type_declaration.var }} : {{ type_declaration.type }}, autogenerated: true
    alias PrimaryKeyType = {{ type_declaration.type }}

    def self.primary_key_name : Symbol?
      :{{ type_declaration.var.stringify }}
    end

    {% if type_declaration.type.stringify == "String" %}
      {% value_generator = type_declaration.value %}

      {% if !value_generator || value_generator && !(value_generator.is_a?(ProcLiteral) || value_generator.is_a?(ProcPointer) || value_generator.is_a?(Call)) %}
          {% type_declaration.type.raise <<-ERROR
            When using a String primary_key, you must also specify a way to generate the value.
            You can provide a class method, a proc or a proc pointer.
            Your value generator must return a non-nullable String.

            Example:
              table do
                primary_key id : String = Random::Secure.hex
                ...
              end

            Or with a proc:
              table do
                primary_key id : String = -> { Random::Secure.hex }
                ...
              end
            ERROR
          %}
      {% end %}

      def self.primary_key_value_generator : String
        {% if value_generator.is_a?(ProcLiteral) || value_generator.is_a?(ProcPointer) %}
          {{ value_generator }}.call
        {% else %}
          {{ value_generator }}
        {% end %}
      end
    {% end %}

    include Avram::PrimaryKeyMethods

    # If not using default 'id' primary key
    {% if type_declaration.var.id != "id".id %}
      # Then point 'id' to the primary key
      def id
        {{ type_declaration.var.id }}
      end
    {% end %}
  end

  macro validate_primary_key
    {% if !@type.has_constant? "PRIMARY_KEY_TYPE" %}
      \{% raise <<-ERROR
        No primary key was specified.

        Example:

          table do
            primary_key id : Int64
            ...
          end
        ERROR
      %}
    {% end %}
  end

  macro default_columns
    primary_key id : Int64
    timestamps
  end

  macro skip_default_columns
    macro default_columns
    end
  end

  macro timestamps
    column created_at : Time, autogenerated: true
    column updated_at : Time, autogenerated: true
  end

  macro setup(step, *args, **named_args)
    {{ step.id }}(
      type: {{ @type }},
      columns: {{ COLUMNS }},
      associations: {{ ASSOCIATIONS }},
      {{ named_args.double_splat }}
    )
  end

  macro validate_columns(model_type)
    {% if COLUMNS.empty? %}
      {% raise <<-ERROR
        #{@type} must define at least one column.

        Example:

          #{model_type.id} do
            primary_key id : Int64
            ...
          end
        ERROR
      %}
    {% end %}
  end

  macro setup_initialize(columns, *args, **named_args)
    def initialize(
        {% for column in columns %}
          @{{ column[:name] }},
        {% end %}
      )
    end
  end

  macro setup_association_queries(associations, *args, **named_args)
    {% for assoc in associations %}
      def {{ assoc[:assoc_name] }}_query
        {% if assoc[:relationship_type] == :has_many %}
          {{ assoc[:base_query_class] }}.new.{{ assoc[:foreign_key].id }}(id)
        {% elsif assoc[:relationship_type] == :belongs_to %}
          {{ assoc[:type] }}::BaseQuery.new.id({{ assoc[:foreign_key].id }})
        {% else %}
          {{ assoc[:type] }}::BaseQuery.new
        {% end %}
      end
    {% end %}
  end

  macro setup_table_schema_enforcer_validations(type, *args, **named_args)
    schema_enforcer_validations << EnsureExistingTable.new(model_class: {{ type.id }})
    schema_enforcer_validations << EnsureMatchingColumns.new(model_class: {{ type.id }})
  end

  macro setup_view_schema_enforcer_validations(type, *args, **named_args)
    schema_enforcer_validations << EnsureExistingTable.new(model_class: {{ type.id }})
    schema_enforcer_validations << EnsureMatchingColumns.new(model_class: {{ type.id }}, check_required: false)
  end

  macro setup_getters(columns, *args, **named_args)
    {% for column in columns %}
      def {{ column[:name] }} : {{ column[:type] }}{{ (column[:nilable] ? "?" : "").id }}
        {{ column[:type] }}.adapter.from_db!(@{{ column[:name] }})
      end
      {% if column[:type].id == Bool.id %}
      def {{ column[:name] }}? : Bool
        !!{{ column[:name] }}
      end
      {% end %}
    {% end %}
  end

  macro column(type_declaration, autogenerated = false, serialize is_serialized = false, allow_blank = false, converter = nil)
    {% if type_declaration.type.is_a?(Union) %}
      {% data_type = type_declaration.type.types.first %}
      {% nilable = true %}
    {% else %}
      {% data_type = type_declaration.type %}
      {% nilable = false %}
    {% end %}
    {% if type_declaration.value || type_declaration.value == false %}
      {% value = type_declaration.value %}
    {% else %}
      {% value = nil %}
    {% end %}

    @[DB::Field(
      ignore: false,
      key: {{ type_declaration.var }},
      {% if is_serialized %}
      converter: JSONConverter({{ data_type }}),
      {% elsif data_type.id == Array(Float64).id %}
      converter: PG::NumericArrayFloatConverter,
      {% elsif converter %}
      converter: {{ converter }},
      {% end %}
    )]
    {% if data_type.is_a?(Generic) || is_serialized %}
      @{{ type_declaration.var }} : {{ data_type }}{% if nilable %}?{% end %}
    {% else %}
      @{{ type_declaration.var }} : {{ data_type }}::Lucky::ColumnType{% if nilable %}?{% end %}
    {% end %}

    {% COLUMNS << {name: type_declaration.var, type: data_type, nilable: nilable.id, autogenerated: autogenerated, value: value, serialized: is_serialized, allow_blank: allow_blank} %}
  end

  macro setup_column_info_methods(columns, *args, **named_args)
    def self.column_names : Array(Symbol)
      columns.map { |column| column[:name] }
    end

    def self.columns : Array({name: Symbol, nilable: Bool, type: String})
      [
        {% for column in columns %}
          {
            name: {{ column[:name].id.symbolize }},
            nilable: {{ column[:nilable] }},
            type: {{ column[:type].id }}.name
          },
        {% end %}
      ]
    end
  end

  macro association(assoc_name, type, relationship_type, foreign_key = nil, through = nil, base_query_class = nil)
    {% ASSOCIATIONS << {type: type, assoc_name: assoc_name.id, foreign_key: foreign_key, relationship_type: relationship_type, through: through, base_query_class: base_query_class} %}
  end
end
