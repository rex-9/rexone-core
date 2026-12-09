# frozen_string_literal: true

# app/services/iam/role_sync_service.rb
module Iam
  class RoleSyncService
    ROLE_DESCRIPTIONS = {
      IamConstants::Role::SUPER_ADMIN => SeedConstants::RoleDescriptions::SUPER_ADMIN,
      IamConstants::Role::ADMIN => SeedConstants::RoleDescriptions::ADMIN,
      IamConstants::Role::TEST_ADMIN => SeedConstants::RoleDescriptions::TEST_ADMIN,
      IamConstants::Role::USER => SeedConstants::RoleDescriptions::USER
    }.freeze

    SYSTEM_ROLES = [
      IamConstants::Role::SUPER_ADMIN,
      IamConstants::Role::ADMIN,
      IamConstants::Role::TEST_ADMIN,
      IamConstants::Role::USER
    ].freeze

    class << self
      def sync!(create_missing_roles: false)
        result = perform_sync(create_missing_roles: create_missing_roles)
        result[:synced_roles]
      end

      def sync_with_report!(create_missing_roles: false)
        started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        result = perform_sync(create_missing_roles: create_missing_roles)
        elapsed_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round

        result[:report].merge(duration_ms: elapsed_ms)
      end

      def sync_role!(role_name, create_if_missing: true, ensure_catalog: true)
        canonical_name = role_name.to_s
        raise ArgumentError, "Unknown system role: #{role_name}" unless SYSTEM_ROLES.include?(canonical_name)

        ensure_all_permissions! if ensure_catalog && [ IamConstants::Role::SUPER_ADMIN, IamConstants::Role::ADMIN ].include?(canonical_name)

        role, = sync_role_with_stats!(canonical_name, create_if_missing: create_if_missing)
        role
      end

      def ensure_all_permissions!
        ensure_catalog_permissions
      end

      private

      def perform_sync(create_missing_roles:)
        created_permissions = ensure_catalog_permissions
        synced_roles = {}
        role_reports = {}

        SYSTEM_ROLES.each do |role_name|
          role, stats = sync_role_with_stats!(role_name, create_if_missing: create_missing_roles)
          synced_roles[role_name] = role if role.present?
          role_reports[role_name] = stats
        end

        resources_count = Iam::Permission::RESOURCES.size
        actions_count = Iam::Permission::ACTIONS.size

        {
          synced_roles: synced_roles,
          report: {
            resources_count: resources_count,
            actions_count: actions_count,
            expected_permissions_count: resources_count * actions_count,
            total_permissions_count: Iam::Permission.count,
            created_permissions: created_permissions,
            roles: role_reports
          }
        }
      end

      def ensure_catalog_permissions
        created = []
        Iam::Permission::RESOURCES.each do |resource|
          Iam::Permission::ACTIONS.each do |action|
            perm = Iam::Permission.find_or_initialize_by(resource: resource, action: action)
            next unless perm.new_record?

            perm.name = "#{action}_#{resource}"
            perm.save!
            created << perm.name
          end
        end
        created
      end

      def sync_role_with_stats!(canonical_name, create_if_missing:)
        created_role = false
        role = if create_if_missing
          existing = Iam::Role.find_by(name: canonical_name)
          if existing
            existing
          else
            created_role = true
            Iam::Role.create!(
              name: canonical_name,
              description: ROLE_DESCRIPTIONS.fetch(canonical_name),
              system: true
            )
          end
        else
          Iam::Role.find_by(name: canonical_name)
        end

        unless role
          return [ nil, { created: false, missing: true, added_count: 0, removed_count: 0, total_count: 0 } ]
        end

        allowed_permissions = resolve_allowed_permissions(canonical_name)
        allowed_permission_ids = allowed_permissions.map(&:id)
        added_count = 0

        allowed_permissions.each do |permission|
          rp = Iam::RolePermission.find_or_initialize_by(role: role, permission: permission)
          if rp.new_record?
            rp.save!
            added_count += 1
          end
        end

        removed_count = 0
        unless canonical_name == IamConstants::Role::SUPER_ADMIN
          removed_count = role.role_permissions.where.not(permission_id: allowed_permission_ids).delete_all
        end

        [
          role,
          {
            created: created_role,
            missing: false,
            added_count: added_count,
            removed_count: removed_count,
            total_count: role.role_permissions.count
          }
        ]
      end

      def resolve_allowed_permissions(role_name)
        case role_name
        when IamConstants::Role::SUPER_ADMIN
          Iam::Permission.all.to_a
        when IamConstants::Role::ADMIN
          Iam::Permission.where.not(resource: IamConstants::Role::RESTRICTED_FOR_ADMIN).to_a
        when IamConstants::Role::USER, IamConstants::Role::TEST_ADMIN
          permissions_from_entries(IamConstants::DefaultPermissions::USER)
        else
          []
        end
      end

      def permissions_from_entries(entries)
        entries.flat_map do |entry|
          entry[:actions].map do |action|
            Iam::Permission.find_or_create_by!(resource: entry[:resource], action: action) do |perm|
              perm.name = "#{action}_#{entry[:resource]}"
            end
          end
        end.uniq(&:id)
      end
    end
  end
end
