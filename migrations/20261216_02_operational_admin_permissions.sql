-- Operational Admin role: narrowly scoped cross-outlet permissions.
-- Depends on 20261216_01_add_operational_admin_role.sql having committed first.

BEGIN;

-- A global operational Admin is a separate role, not a global administrator.
ALTER TABLE public.branch_memberships
  DROP CONSTRAINT IF EXISTS global_role_scope;

ALTER TABLE public.branch_memberships
  ADD CONSTRAINT global_role_scope CHECK (
    ((role = ANY (ARRAY[
      'owner'::public.akbms_role,
      'central_admin'::public.akbms_role,
      'admin'::public.akbms_role
    ])) AND branch_id IS NULL)
    OR (role = 'branch_manager'::public.akbms_role)
    OR ((role = 'employee'::public.akbms_role) AND branch_id IS NOT NULL)
  );

CREATE OR REPLACE FUNCTION public.is_operational_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.branch_memberships bm
    JOIN public.employee_records er
      ON er.auth_user_id = bm.user_id
     AND er.employment_status = 'active'
    WHERE bm.user_id = auth.uid()
      AND bm.branch_id IS NULL
      AND bm.role = 'admin'::public.akbms_role
  );
$function$;

REVOKE ALL ON FUNCTION public.is_operational_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_operational_admin() TO authenticated;

-- Only Owner can assign the global operational Admin role.
-- Existing employee and branch-manager assignment behavior is preserved.
CREATE OR REPLACE FUNCTION public.akbms_assign_employee(
  p_user_id uuid,
  p_full_name text,
  p_phone text,
  p_branch_id uuid,
  p_role text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
DECLARE
  v_owner boolean;
  v_manager boolean;
  v_email text;
  v_membership_branch_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Login diperlukan.'; END IF;
  IF p_user_id IS NULL OR p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Pilih akun karyawan yang berbeda dari akun Anda.';
  END IF;
  IF p_role NOT IN ('employee','branch_manager','admin') THEN
    RAISE EXCEPTION 'Peran tidak valid.';
  END IF;
  IF NULLIF(TRIM(COALESCE(p_full_name,'')),'') IS NULL THEN
    RAISE EXCEPTION 'Nama karyawan wajib diisi.';
  END IF;

  SELECT EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE user_id=auth.uid() AND branch_id IS NULL AND role='owner'
  ) INTO v_owner;

  IF p_role='admin' THEN
    IF NOT v_owner THEN
      RAISE EXCEPTION 'Hanya Owner yang dapat menetapkan Admin operasional.';
    END IF;
    IF p_branch_id IS NOT NULL THEN
      RAISE EXCEPTION 'Admin operasional adalah peran global dan tidak ditempatkan pada satu outlet.';
    END IF;
    v_membership_branch_id := NULL;
  ELSE
    IF p_branch_id IS NULL OR NOT EXISTS(
      SELECT 1 FROM public.branches WHERE id=p_branch_id AND is_active=true
    ) THEN
      RAISE EXCEPTION 'Outlet tidak ditemukan atau tidak aktif.';
    END IF;
    v_membership_branch_id := p_branch_id;
  END IF;

  SELECT lower(email) INTO v_email
  FROM auth.users
  WHERE id=p_user_id AND email_confirmed_at IS NOT NULL;

  IF v_email IS NULL THEN
    RAISE EXCEPTION 'Akun pengguna tidak ditemukan atau email belum diverifikasi.';
  END IF;

  SELECT
    EXISTS(
      SELECT 1 FROM public.branch_memberships
      WHERE user_id=auth.uid() AND branch_id IS NULL AND role='branch_manager'
    )
    OR EXISTS(
      SELECT 1 FROM public.branch_memberships
      WHERE user_id=auth.uid() AND branch_id=p_branch_id AND role='branch_manager'
    )
  INTO v_manager;

  IF NOT v_owner AND NOT v_manager THEN
    RAISE EXCEPTION 'Hanya Owner atau Manager pada outlet terkait yang dapat mengelola penugasan.';
  END IF;
  IF p_role IN ('branch_manager','admin') AND NOT v_owner THEN
    RAISE EXCEPTION 'Hanya Owner yang dapat menetapkan peran Manager atau Admin operasional.';
  END IF;

  IF EXISTS(SELECT 1 FROM public.branch_memberships WHERE user_id=p_user_id) THEN
    RAISE EXCEPTION 'Akun ini sudah memiliki penugasan akses. Gunakan menu ubah penugasan.';
  END IF;
  IF EXISTS(SELECT 1 FROM public.employee_records WHERE auth_user_id=p_user_id) THEN
    RAISE EXCEPTION 'Akun ini sudah terhubung dengan data karyawan.';
  END IF;
  IF EXISTS(SELECT 1 FROM public.employee_records WHERE lower(email)=v_email) THEN
    RAISE EXCEPTION 'Data karyawan dengan email ini sudah ada. Gunakan Data Master untuk menghubungkan akun ke data karyawan tersebut.';
  END IF;

  INSERT INTO public.profiles(id,full_name,phone,is_active)
  VALUES(p_user_id,TRIM(p_full_name),NULLIF(TRIM(COALESCE(p_phone,'')),''),true)
  ON CONFLICT(id) DO UPDATE
    SET full_name=EXCLUDED.full_name,phone=EXCLUDED.phone,is_active=true;

  INSERT INTO public.employee_records(
    full_name,phone,email,branch_id,employment_status,auth_user_id,created_by
  ) VALUES(
    TRIM(p_full_name),NULLIF(TRIM(COALESCE(p_phone,'')),''),v_email,
    v_membership_branch_id,'active',p_user_id,auth.uid()
  );

  INSERT INTO public.branch_memberships(user_id,branch_id,role)
  VALUES(p_user_id,v_membership_branch_id,p_role::public.akbms_role);

  RETURN jsonb_build_object(
    'success',true,
    'message',CASE WHEN p_role='admin'
      THEN 'Admin operasional berhasil ditetapkan untuk seluruh outlet.'
      ELSE 'Profil, data karyawan, dan penugasan tersimpan.'
    END
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_assign_employee(uuid,text,text,uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_assign_employee(uuid,text,text,uuid,text) TO authenticated;

-- Admin can operate POS at any active outlet, but this does not grant branch
-- management or stock-distribution permissions.
CREATE OR REPLACE FUNCTION public.can_operate_pos_branch(target_branch uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.branches b
    WHERE b.id=target_branch AND b.is_active=true
  )
  AND (
    public.is_global_admin()
    OR public.is_operational_admin()
    OR public.can_manage_branch(target_branch)
    OR EXISTS (
      SELECT 1 FROM public.branch_memberships bm
      WHERE bm.user_id=auth.uid()
        AND bm.branch_id=target_branch
        AND bm.role='employee'
    )
  );
$function$;

-- Admin can submit expenses to any active outlet; submissions are always pending.
CREATE POLICY operational_expenses_admin_insert_all_branches
ON public.operational_expenses
FOR INSERT TO authenticated
WITH CHECK (
  public.is_operational_admin()
  AND branch_id IS NOT NULL
  AND EXISTS (
    SELECT 1 FROM public.branches b
    WHERE b.id=operational_expenses.branch_id AND b.is_active=true
  )
  AND auth.uid()=created_by
  AND status='pending'
  AND approved_by IS NULL
  AND approved_at IS NULL
);

CREATE POLICY operational_expenses_admin_read_all_branches
ON public.operational_expenses
FOR SELECT TO authenticated
USING (public.is_operational_admin() AND branch_id IS NOT NULL);

-- Cross-outlet read-only policies. No write policies are added by this migration.
-- Do not grant direct SELECT on branches to operational Admin: the table
-- contains exact latitude/longitude and geofence configuration. Use safe RPCs.
CREATE OR REPLACE FUNCTION public.akbms_admin_read_branches()
RETURNS TABLE(
  id uuid,
  branch_code text,
  branch_name text,
  address text,
  is_active boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_operational_admin() THEN
    RAISE EXCEPTION 'Akses hanya untuk Admin operasional.';
  END IF;
  RETURN QUERY
  SELECT b.id,b.branch_code,b.branch_name,b.address,b.is_active
  FROM public.branches b
  ORDER BY b.branch_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.akbms_list_pos_branches()
RETURNS TABLE(
  id uuid,
  branch_name text,
  branch_code text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT b.id,b.branch_name,b.branch_code
  FROM public.branches b
  WHERE public.can_operate_pos_branch(b.id)
  ORDER BY b.branch_name;
$function$;

REVOKE ALL ON FUNCTION public.akbms_admin_read_branches() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.akbms_list_pos_branches() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_admin_read_branches() TO authenticated;
GRANT EXECUTE ON FUNCTION public.akbms_list_pos_branches() TO authenticated;
 
-- Prevent legacy/multiple memberships from reopening direct branch reads to
-- operational Admin. Owners and central admins retain their existing access.
DROP POLICY IF EXISTS branch_read ON public.branches;
CREATE POLICY branch_read
ON public.branches FOR SELECT TO authenticated
USING (
  public.is_global_admin()
  OR (
    NOT public.is_operational_admin()
    AND public.is_branch_member(id)
  )
);

CREATE POLICY branch_inventory_operational_admin_read
ON public.branch_inventory FOR SELECT TO authenticated
USING (public.is_operational_admin());

-- POS requires branch-specific sale prices. Admin may read prices to ring sales,
-- but receives no INSERT/UPDATE/DELETE permission on this table.
CREATE POLICY branch_prices_operational_admin_pos_read
ON public.branch_product_prices FOR SELECT TO authenticated
USING (
  public.is_operational_admin()
  AND EXISTS (
    SELECT 1 FROM public.branches b
    WHERE b.id=branch_product_prices.branch_id AND b.is_active=true
  )
);

-- Cash sessions are intentionally excluded: operational Admin may use POS,
-- but does not receive broad visibility into cash drawer reconciliation.

CREATE POLICY daily_material_usage_operational_admin_read
ON public.daily_material_usage FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY recipe_consumption_operational_admin_read
ON public.daily_recipe_consumption FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY daily_sales_operational_admin_read
ON public.daily_sales FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY daily_sales_items_operational_admin_read
ON public.daily_sales_items FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.daily_sales s
    WHERE s.id=daily_sales_items.daily_sale_id
      AND public.is_operational_admin()
  )
);

CREATE POLICY employee_schedules_operational_admin_read
ON public.employee_schedules FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY inventory_movements_operational_admin_read
ON public.inventory_movements FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY pos_transactions_operational_admin_read
ON public.pos_transactions FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY pos_items_operational_admin_read
ON public.pos_transaction_items FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.pos_transactions t
    WHERE t.id=pos_transaction_items.transaction_id
      AND public.is_operational_admin()
  )
);

CREATE POLICY pos_item_addons_operational_admin_read
ON public.pos_transaction_item_addons FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.pos_transaction_items pi
    JOIN public.pos_transactions t ON t.id=pi.transaction_id
    WHERE pi.id=pos_transaction_item_addons.transaction_item_id
      AND public.is_operational_admin()
  )
);

CREATE POLICY pos_ingredient_usage_operational_admin_read
ON public.pos_transaction_ingredient_usage FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY stock_transfers_operational_admin_read
ON public.stock_transfers FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY stock_transfer_items_operational_admin_read
ON public.stock_transfer_items FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.stock_transfers t
    WHERE t.id=stock_transfer_items.transfer_id
      AND public.is_operational_admin()
  )
);

CREATE POLICY warehouse_inventory_operational_admin_read
ON public.warehouse_inventory FOR SELECT TO authenticated
USING (public.is_operational_admin());

CREATE POLICY warehouse_movements_operational_admin_read
ON public.warehouse_movements FOR SELECT TO authenticated
USING (public.is_operational_admin());

-- Do not expose attendance GPS coordinates, photo paths, KTP data, payroll,
-- employee pay settings, or unrestricted profiles to operational Admin.
CREATE OR REPLACE FUNCTION public.akbms_admin_read_employee_directory()
RETURNS TABLE(
  employee_id uuid,
  full_name text,
  position_name text,
  branch_id uuid,
  branch_name text,
  employment_status text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_operational_admin() THEN
    RAISE EXCEPTION 'Akses hanya untuk Admin operasional.';
  END IF;

  RETURN QUERY
  SELECT er.id,er.full_name,er.position_name,er.branch_id,b.branch_name,er.employment_status
  FROM public.employee_records er
  LEFT JOIN public.branches b ON b.id=er.branch_id
  ORDER BY er.full_name;
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_admin_read_employee_directory() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_admin_read_employee_directory() TO authenticated;

CREATE OR REPLACE FUNCTION public.akbms_admin_read_attendance(
  p_from date DEFAULT ((now() AT TIME ZONE 'Asia/Jakarta')::date - 30),
  p_to date DEFAULT (now() AT TIME ZONE 'Asia/Jakarta')::date
)
RETURNS TABLE(
  attendance_id uuid,
  employee_name text,
  branch_id uuid,
  branch_name text,
  attendance_type text,
  recorded_at timestamptz,
  location_accuracy_m double precision,
  notes text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_operational_admin() THEN
    RAISE EXCEPTION 'Akses hanya untuk Admin operasional.';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_from>p_to OR p_to-p_from>90 THEN
    RAISE EXCEPTION 'Rentang absensi maksimal 91 hari.';
  END IF;

  RETURN QUERY
  SELECT ar.id,
         COALESCE(pr.full_name,er.full_name,'Karyawan'),
         ar.branch_id,b.branch_name,ar.attendance_type,ar.recorded_at,
         ar.location_accuracy_m,ar.notes
  FROM public.attendance_records ar
  LEFT JOIN public.profiles pr ON pr.id=ar.employee_user_id
  LEFT JOIN public.employee_records er ON er.auth_user_id=ar.employee_user_id
  LEFT JOIN public.branches b ON b.id=ar.branch_id
  WHERE ar.recorded_at >= (p_from::timestamp AT TIME ZONE 'Asia/Jakarta')
    AND ar.recorded_at < ((p_to + 1)::timestamp AT TIME ZONE 'Asia/Jakarta')
  ORDER BY ar.recorded_at DESC;
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_admin_read_employee_directory() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.akbms_admin_read_attendance(date,date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_admin_read_employee_directory() TO authenticated;
GRANT EXECUTE ON FUNCTION public.akbms_admin_read_attendance(date,date) TO authenticated;

-- Receipt-only warehouse stock-in for operational Admin. Owner and global
-- Manager retain their existing adjustment capabilities.
CREATE OR REPLACE FUNCTION public.akbms_adjust_warehouse_stock(
  p_product_id uuid,
  p_movement_type text,
  p_quantity numeric,
  p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_id uuid;
  v_current numeric(14,3);
  v_can_manage boolean;
  v_is_admin boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Silakan login terlebih dahulu.';
  END IF;

  v_can_manage := public.is_owner() OR public.is_global_manager();
  v_is_admin := public.is_operational_admin();

  IF NOT v_can_manage AND NOT v_is_admin THEN
    RAISE EXCEPTION 'Anda tidak memiliki hak mengubah stok gudang.';
  END IF;
  IF v_is_admin AND NOT v_can_manage AND p_movement_type IS DISTINCT FROM 'receipt' THEN
    RAISE EXCEPTION 'Admin operasional hanya boleh mencatat barang masuk dari pemasok.';
  END IF;
  IF p_movement_type NOT IN ('opening','receipt','adjustment_in','adjustment_out') THEN
    RAISE EXCEPTION 'Jenis pergerakan gudang tidak valid.';
  END IF;
  IF p_quantity IS NULL OR p_quantity<=0 THEN
    RAISE EXCEPTION 'Jumlah harus lebih besar dari nol.';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.products WHERE id=p_product_id AND is_active=true) THEN
    RAISE EXCEPTION 'Produk tidak ditemukan atau tidak aktif.';
  END IF;
  IF v_is_admin AND NOT v_can_manage AND NOT EXISTS(
    SELECT 1 FROM public.products
    WHERE id=p_product_id AND is_active=true AND product_type='ingredient'
  ) THEN
    RAISE EXCEPTION 'Admin operasional hanya boleh menerima stok bahan baku.';
  END IF;

  SELECT COALESCE(quantity,0) INTO v_current
  FROM public.warehouse_inventory
  WHERE product_id=p_product_id
  FOR UPDATE;
  IF NOT FOUND THEN v_current:=0; END IF;

  IF p_movement_type='opening' THEN
    IF v_current<>0 OR EXISTS(
      SELECT 1 FROM public.warehouse_movements
      WHERE product_id=p_product_id AND movement_type='opening'
    ) THEN
      RAISE EXCEPTION 'Stok awal produk ini sudah pernah dicatat atau stoknya sudah ada. Gunakan Barang masuk dari pemasok atau Penyesuaian tambah.';
    END IF;
  END IF;

  INSERT INTO public.warehouse_inventory(product_id,quantity,updated_at)
  VALUES(p_product_id,CASE WHEN p_movement_type='adjustment_out' THEN -p_quantity ELSE p_quantity END,now())
  ON CONFLICT(product_id) DO UPDATE
    SET quantity=public.warehouse_inventory.quantity+EXCLUDED.quantity,updated_at=now();

  IF EXISTS(
    SELECT 1 FROM public.warehouse_inventory
    WHERE product_id=p_product_id AND quantity<0
  ) THEN
    RAISE EXCEPTION 'Stok gudang tidak mencukupi.';
  END IF;

  INSERT INTO public.warehouse_movements(product_id,movement_type,quantity,notes,created_by)
  VALUES(p_product_id,p_movement_type,p_quantity,NULLIF(TRIM(p_notes),''),auth.uid())
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_adjust_warehouse_stock(uuid,text,numeric,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_adjust_warehouse_stock(uuid,text,numeric,text) TO authenticated;

-- Read-only direct-use stock summary across all outlets. Raw receipt and
-- allocation tables remain restricted; the RPC exposes only available quantities.
CREATE OR REPLACE FUNCTION public.akbms_admin_read_direct_use_stock()
RETURNS TABLE(
  branch_id uuid,
  branch_name text,
  product_id uuid,
  product_name text,
  unit text,
  quantity_available numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_operational_admin() THEN
    RAISE EXCEPTION 'Akses hanya untuk Admin operasional.';
  END IF;

  RETURN QUERY
  SELECT b.id,b.branch_name,p.id,p.product_name,p.unit,
         COALESCE(SUM(GREATEST(
           0,
           ROUND(r.quantity_received * p.stock_conversion_factor,3)
           - r.quantity_returned_base
           - COALESCE(u.used_base,0)
         )),0) / NULLIF(p.stock_conversion_factor,0) AS quantity_available
  FROM public.branches b
  CROSS JOIN public.products p
  LEFT JOIN public.branch_direct_use_receipts r
    ON r.branch_id=b.id AND r.product_id=p.id
  LEFT JOIN LATERAL (
    SELECT SUM(a.quantity_base) AS used_base
    FROM public.branch_direct_use_allocations a
    WHERE a.receipt_id=r.id
  ) u ON true
  WHERE p.inventory_mode='direct_use'
    AND p.is_active=true
  GROUP BY b.id,b.branch_name,p.id,p.product_name,p.unit,p.stock_conversion_factor
  ORDER BY b.branch_name,p.product_name;
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_admin_read_direct_use_stock() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_admin_read_direct_use_stock() TO authenticated;

-- Read-only schedule feed with employee and branch labels; no schedule mutation.
CREATE OR REPLACE FUNCTION public.akbms_admin_read_schedules(
  p_from date DEFAULT ((now() AT TIME ZONE 'Asia/Jakarta')::date - 7),
  p_to date DEFAULT ((now() AT TIME ZONE 'Asia/Jakarta')::date + 30)
)
RETURNS TABLE(
  schedule_id uuid,
  employee_name text,
  branch_id uuid,
  branch_name text,
  work_date date,
  start_time time,
  end_time time,
  notes text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_operational_admin() THEN
    RAISE EXCEPTION 'Akses hanya untuk Admin operasional.';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_from>p_to OR p_to-p_from>90 THEN
    RAISE EXCEPTION 'Rentang jadwal maksimal 91 hari.';
  END IF;

  RETURN QUERY
  SELECT es.id,
         COALESCE(pr.full_name,er.full_name,'Karyawan'),
         es.branch_id,b.branch_name,es.work_date,es.start_time,es.end_time,es.notes
  FROM public.employee_schedules es
  LEFT JOIN public.profiles pr ON pr.id=es.employee_user_id
  LEFT JOIN public.employee_records er ON er.auth_user_id=es.employee_user_id
  LEFT JOIN public.branches b ON b.id=es.branch_id
  WHERE es.work_date BETWEEN p_from AND p_to
  ORDER BY es.work_date,es.start_time,b.branch_name;
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_admin_read_schedules(date,date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_admin_read_schedules(date,date) TO authenticated;

-- Preserve existing-account assignment flows while allowing Owner to assign
-- the new global operational Admin role to an already linked employee.
CREATE OR REPLACE FUNCTION public.akbms_apply_employee_assignment(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_branch_id uuid,
  p_role text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
DECLARE
  v_employee public.employee_records%rowtype;
  v_is_owner boolean;
  v_is_global_manager boolean;
  v_is_branch_manager boolean;
BEGIN
  IF p_actor_user_id IS NULL OR p_employee_id IS NULL THEN
    RAISE EXCEPTION 'Akun pemohon dan karyawan wajib diisi.';
  END IF;
  IF p_role NOT IN ('employee','branch_manager','central_admin','admin') THEN
    RAISE EXCEPTION 'Peran tidak valid.';
  END IF;
  IF p_role='employee' AND p_branch_id IS NULL THEN
    RAISE EXCEPTION 'Kasir/Karyawan wajib ditempatkan pada satu outlet.';
  END IF;
  IF p_role IN ('central_admin','admin') AND p_branch_id IS NOT NULL THEN
    RAISE EXCEPTION 'Admin global tidak ditempatkan pada satu outlet.';
  END IF;
  IF p_branch_id IS NOT NULL AND NOT EXISTS(
    SELECT 1 FROM public.branches WHERE id=p_branch_id AND is_active=true
  ) THEN
    RAISE EXCEPTION 'Outlet tidak ditemukan atau tidak aktif.';
  END IF;

  SELECT EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE user_id=p_actor_user_id AND role='owner' AND branch_id IS NULL
  ) INTO v_is_owner;
  SELECT EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE user_id=p_actor_user_id AND role='branch_manager' AND branch_id IS NULL
  ) INTO v_is_global_manager;
  SELECT EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE user_id=p_actor_user_id AND role='branch_manager' AND branch_id=p_branch_id
  ) INTO v_is_branch_manager;

  IF NOT v_is_owner AND NOT v_is_global_manager AND NOT v_is_branch_manager THEN
    RAISE EXCEPTION 'Hanya Owner atau Manager pada outlet terkait yang dapat mengubah penugasan.';
  END IF;
  IF p_role IN ('branch_manager','central_admin','admin') AND NOT v_is_owner THEN
    RAISE EXCEPTION 'Hanya Owner yang dapat menetapkan Manager, Admin Pusat, atau Admin operasional.';
  END IF;

  SELECT * INTO v_employee
  FROM public.employee_records
  WHERE id=p_employee_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Data karyawan tidak ditemukan.'; END IF;
  IF v_employee.employment_status<>'active' THEN
    RAISE EXCEPTION 'Penugasan hanya dapat diubah untuk karyawan aktif.';
  END IF;
  IF v_employee.auth_user_id IS NULL THEN
    RAISE EXCEPTION 'Akun karyawan belum terhubung.';
  END IF;
  IF EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE user_id=v_employee.auth_user_id AND role='owner'
  ) THEN
    RAISE EXCEPTION 'Akun Owner tidak dapat diubah melalui penugasan karyawan.';
  END IF;
  IF NOT v_is_owner AND EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE user_id=v_employee.auth_user_id
      AND role IN ('admin','central_admin')
  ) THEN
    RAISE EXCEPTION 'Hanya Owner yang dapat mengubah penugasan Admin global.';
  END IF;

  DELETE FROM public.branch_memberships
  WHERE user_id=v_employee.auth_user_id
    AND role IN ('employee','branch_manager','central_admin','admin');

  INSERT INTO public.branch_memberships(user_id,branch_id,role)
  VALUES(v_employee.auth_user_id,p_branch_id,p_role::public.akbms_role);

  UPDATE public.employee_records
  SET branch_id=p_branch_id,updated_at=now()
  WHERE id=p_employee_id;

  RETURN jsonb_build_object('success',true,'branch_id',p_branch_id,'role',p_role);
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) TO service_role;

-- Allow Owner to link an existing, unassigned Auth account directly to the
-- global operational Admin role. Existing employee/manager linking is preserved.
CREATE OR REPLACE FUNCTION public.akbms_link_employee_account_atomic(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_auth_user_id uuid,
  p_branch_id uuid,
  p_role text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
DECLARE
  v_employee public.employee_records%rowtype;
  v_email text;
BEGIN
  IF p_actor_user_id IS NULL OR p_employee_id IS NULL OR p_auth_user_id IS NULL THEN
    RAISE EXCEPTION 'Owner, data karyawan, dan akun login wajib diisi.';
  END IF;
  IF NOT EXISTS(
    SELECT 1 FROM public.branch_memberships
    WHERE user_id=p_actor_user_id AND role='owner' AND branch_id IS NULL
  ) THEN
    RAISE EXCEPTION 'Hanya Owner yang dapat menghubungkan akun karyawan.';
  END IF;
  IF p_role NOT IN ('employee','branch_manager','central_admin','admin') THEN
    RAISE EXCEPTION 'Peran pengaitan akun tidak valid.';
  END IF;
  IF p_role IN ('central_admin','admin') AND p_branch_id IS NOT NULL THEN
    RAISE EXCEPTION 'Admin global tidak ditempatkan pada satu outlet.';
  END IF;
  IF p_role='employee' AND p_branch_id IS NULL THEN
    RAISE EXCEPTION 'Kasir/Karyawan harus ditempatkan pada satu outlet.';
  END IF;
  -- A branch_manager with NULL branch_id remains the existing global Manager scope.
  IF p_branch_id IS NOT NULL AND NOT EXISTS(
    SELECT 1 FROM public.branches WHERE id=p_branch_id AND is_active=true
  ) THEN
    RAISE EXCEPTION 'Outlet tidak ditemukan atau tidak aktif.';
  END IF;

  SELECT lower(email) INTO v_email
  FROM auth.users
  WHERE id=p_auth_user_id AND email_confirmed_at IS NOT NULL;
  IF v_email IS NULL THEN
    RAISE EXCEPTION 'Akun belum memiliki email terverifikasi.';
  END IF;

  SELECT * INTO v_employee
  FROM public.employee_records
  WHERE id=p_employee_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karyawan tidak ditemukan.'; END IF;
  IF v_employee.employment_status<>'active' THEN
    RAISE EXCEPTION 'Hanya karyawan aktif yang dapat dihubungkan.';
  END IF;
  IF v_employee.auth_user_id IS NOT NULL THEN
    RAISE EXCEPTION 'Karyawan sudah terhubung dengan akun login.';
  END IF;
  IF EXISTS(SELECT 1 FROM public.employee_records WHERE auth_user_id=p_auth_user_id) THEN
    RAISE EXCEPTION 'Akun ini sudah terhubung dengan data karyawan lain.';
  END IF;
  IF EXISTS(SELECT 1 FROM public.branch_memberships WHERE user_id=p_auth_user_id) THEN
    RAISE EXCEPTION 'Akun ini sudah memiliki penugasan akses.';
  END IF;

  INSERT INTO public.profiles(id,full_name)
  VALUES(p_auth_user_id,v_employee.full_name)
  ON CONFLICT(id) DO UPDATE SET full_name=EXCLUDED.full_name;

  INSERT INTO public.branch_memberships(user_id,branch_id,role)
  VALUES(p_auth_user_id,p_branch_id,p_role::public.akbms_role);

  UPDATE public.employee_records
  SET auth_user_id=p_auth_user_id,email=v_email,branch_id=p_branch_id,updated_at=now()
  WHERE id=p_employee_id;

  RETURN jsonb_build_object('success',true,'email',v_email,'role',p_role,'branch_id',p_branch_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text) TO service_role;


-- The UI reads transaction headers directly for POS history and reporting.
-- RLS policies above remain the row-level boundary; table SELECT privileges
-- must also be present or PostgREST returns permission denied before RLS.
REVOKE SELECT ON TABLE
  public.pos_transactions,
  public.pos_transaction_items,
  public.pos_transaction_item_addons,
  public.pos_transaction_ingredient_usage
FROM PUBLIC, anon;

GRANT SELECT ON TABLE
  public.pos_transactions,
  public.pos_transaction_items,
  public.pos_transaction_item_addons,
  public.pos_transaction_ingredient_usage
TO authenticated;

COMMIT;
