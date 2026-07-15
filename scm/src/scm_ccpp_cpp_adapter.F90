!> \file scm_ccpp_cpp_adapter.F90
!! Adapter module mapping legacy scm_ccpp_cap subroutine signatures
!! to the C++ framework bridge (ccpp_framework_bridge).
!!
!! This module provides the same public interface as the capgen-generated
!! scm_ccpp_cap module (ccpp_register, ccpp_init, ccpp_physics_init, etc.)
!! so that scm.F90 and scm_time_integration.F90 can use it transparently
!! via preprocessor selection (#ifdef USE_CPP_FRAMEWORK).

module scm_ccpp_cap
  use iso_c_binding
  use ccpp_framework_bridge
  ! USE the real generated suite cap for state initialization/registration.
  ! The generated cap's ccpp_register/ccpp_init set up internal state
  ! (ccpp_suite_state, state_alloc) that the group cap subroutines depend on.
  ! We delegate register/init/final to the generated cap and only intercept
  ! physics dispatch (ccpp_physics_*) to route through the C++ orchestrator.
  use ccpp_SCM_GFS_v16_cap, only: &
      SCM_GFS_v16_register => SCM_GFS_v16_register, &
      SCM_GFS_v16_init => SCM_GFS_v16_init, &
      SCM_GFS_v16_final => SCM_GFS_v16_final
  use ccpp_SCM_GFS_v16_ps_cap, only: &
      SCM_GFS_v16_ps_register => SCM_GFS_v16_ps_register, &
      SCM_GFS_v16_ps_init => SCM_GFS_v16_ps_init, &
      SCM_GFS_v16_ps_final => SCM_GFS_v16_ps_final
  implicit none

  private
  public :: ccpp_register, ccpp_init, ccpp_physics_init, &
            ccpp_physics_timestep_init, ccpp_physics_run, &
            ccpp_physics_timestep_final, ccpp_physics_final, ccpp_final

  !> Buffered suite name from ccpp_register, used in subsequent calls
  character(len=256), private :: buffered_suite_name = ''

  !> Maximum length for C-side error messages
  integer, parameter, private :: ERRMSG_LEN = 512

contains

  !-----------------------------------------------------------------------
  !> Convert a Fortran string to a null-terminated C string (allocatable).
  !-----------------------------------------------------------------------
  function f_to_c_string(fstr) result(cstr)
    character(len=*), intent(in) :: fstr
    character(len=1, kind=c_char), allocatable :: cstr(:)
    integer :: i, slen
    slen = len_trim(fstr)
    allocate(cstr(slen + 1))
    do i = 1, slen
      cstr(i) = fstr(i:i)
    end do
    cstr(slen + 1) = c_null_char
  end function f_to_c_string

  !-----------------------------------------------------------------------
  !> Copy a C character buffer into a Fortran string, stopping at null.
  !-----------------------------------------------------------------------
  subroutine c_to_f_string(cbuf, fstr)
    character(c_char), intent(in)  :: cbuf(*)
    character(len=*),  intent(out) :: fstr
    integer :: i
    fstr = ''
    do i = 1, len(fstr)
      if (cbuf(i) == c_null_char) exit
      fstr(i:i) = cbuf(i)
    end do
  end subroutine c_to_f_string

  !> Register a physics suite — delegates to the generated suite cap to
  !> set up internal state (ccpp_suite_state), then also informs the C++ framework.
  subroutine ccpp_register(suite_name, errmsg, errflg)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    errflg = 0
    errmsg = ''
    buffered_suite_name = trim(suite_name)
    ! Delegate to generated cap's register to set up suite state
    if (trim(suite_name) == 'SCM_GFS_v16_ps') then
      call SCM_GFS_v16_ps_register(errmsg, errflg)
    else
      call SCM_GFS_v16_register(errmsg, errflg)
    end if
  end subroutine ccpp_register

  !> Initialize the CCPP framework — delegates to the generated suite cap
  !> to allocate suite state, then also initializes the C++ framework.
  subroutine ccpp_init(suite_name, errmsg, errflg)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    character(len=1, kind=c_char), allocatable :: c_suite(:)
    character(c_char) :: c_errmsg(ERRMSG_LEN)
    integer(c_int)    :: rc
    type(c_ptr)    :: host_ptrs(1)
    integer(c_int) :: dims(1)
    errflg = 0
    errmsg = ''
    ! Delegate to generated cap's init to set up suite state (state_alloc etc.)
    if (trim(buffered_suite_name) == 'SCM_GFS_v16_ps') then
      call SCM_GFS_v16_ps_init(errmsg, errflg)
    else
      call SCM_GFS_v16_init(errmsg, errflg)
    end if
    if (errflg /= 0) return
    ! Also initialize the C++ framework orchestrator
    if (len_trim(buffered_suite_name) > 0) then
      c_suite = f_to_c_string(buffered_suite_name)
    else
      c_suite = f_to_c_string(suite_name)
    end if
    host_ptrs(1) = c_null_ptr
    dims(1) = 0_c_int
    c_errmsg(1) = c_null_char
    rc = ccpp_framework_init(c_suite, 1_c_int, host_ptrs, dims, &
                             0_c_int, c_errmsg, int(ERRMSG_LEN, c_int))
    if (rc /= 0) then
      errflg = int(rc)
      call c_to_f_string(c_errmsg, errmsg)
    end if
    deallocate(c_suite)
  end subroutine ccpp_init

  !-----------------------------------------------------------------------
  !> Helper: call ccpp_framework_run with a given phase string.
  !-----------------------------------------------------------------------
  subroutine call_framework_run(suite_name, group_name, phase, errmsg, errflg, lb, ub, nphys_threads)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(in)    :: group_name
    character(len=*), intent(in)    :: phase
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    integer,          intent(in), optional :: lb
    integer,          intent(in), optional :: ub
    integer,          intent(in), optional :: nphys_threads
    integer(c_int) :: lb_val, ub_val, nphys_val, rc
    character(c_char) :: c_errmsg(ERRMSG_LEN)
    character(len=1, kind=c_char), allocatable :: c_suite(:)
    character(len=1, kind=c_char), allocatable :: c_group(:)
    character(len=1, kind=c_char), allocatable :: c_phase(:)
    lb_val = 1_c_int
    ub_val = 1_c_int
    nphys_val = 1_c_int
    if (present(lb)) lb_val = int(lb, c_int)
    if (present(ub)) ub_val = int(ub, c_int)
    if (present(nphys_threads)) nphys_val = int(nphys_threads, c_int)
    errmsg = ''
    errflg = 0
    c_suite = f_to_c_string(suite_name)
    c_group = f_to_c_string(group_name)
    c_phase = f_to_c_string(phase)
    c_errmsg(1) = c_null_char
    rc = ccpp_framework_run(c_suite, c_group, c_phase, &
        lb_val, ub_val, nphys_val, c_errmsg, int(ERRMSG_LEN, c_int))
    if (rc /= 0) then
      errflg = int(rc)
      call c_to_f_string(c_errmsg, errmsg)
      if (len_trim(errmsg) == 0) errmsg = 'ccpp_framework_run returned error'
    end if
    deallocate(c_suite)
    deallocate(c_group)
    deallocate(c_phase)
  end subroutine call_framework_run

  !> Initialize physics (phase = "init").
  subroutine ccpp_physics_init(suite_name, group_name, errmsg, errflg, lb, ub, nphys_threads)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(in)    :: group_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    integer,          intent(in), optional :: lb, ub, nphys_threads
    call call_framework_run(suite_name, group_name, "init", errmsg, errflg, lb, ub, nphys_threads)
  end subroutine ccpp_physics_init

  !> Timestep initialization (phase = "timestep_init").
  subroutine ccpp_physics_timestep_init(suite_name, group_name, errmsg, errflg, lb, ub, nphys_threads)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(in)    :: group_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    integer,          intent(in), optional :: lb, ub, nphys_threads
    call call_framework_run(suite_name, group_name, "timestep_init", errmsg, errflg, lb, ub, nphys_threads)
  end subroutine ccpp_physics_timestep_init

  !> Run physics (phase = "run").
  subroutine ccpp_physics_run(suite_name, group_name, errmsg, errflg, lb, ub, nphys_threads)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(in)    :: group_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    integer,          intent(in), optional :: lb, ub, nphys_threads
    call call_framework_run(suite_name, group_name, "run", errmsg, errflg, lb, ub, nphys_threads)
  end subroutine ccpp_physics_run

  !> Timestep finalization (phase = "timestep_final").
  subroutine ccpp_physics_timestep_final(suite_name, group_name, errmsg, errflg, lb, ub, nphys_threads)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(in)    :: group_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    integer,          intent(in), optional :: lb, ub, nphys_threads
    call call_framework_run(suite_name, group_name, "timestep_final", errmsg, errflg, lb, ub, nphys_threads)
  end subroutine ccpp_physics_timestep_final

  !> Finalize physics (phase = "final").
  subroutine ccpp_physics_final(suite_name, group_name, errmsg, errflg, lb, ub, nphys_threads)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(in)    :: group_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    integer,          intent(in), optional :: lb, ub, nphys_threads
    call call_framework_run(suite_name, group_name, "final", errmsg, errflg, lb, ub, nphys_threads)
  end subroutine ccpp_physics_final

  !> Finalize the CCPP framework.
  subroutine ccpp_final(suite_name, errmsg, errflg)
    character(len=*), intent(in)    :: suite_name
    character(len=*), intent(out)   :: errmsg
    integer,          intent(out)   :: errflg
    character(c_char) :: c_errmsg(ERRMSG_LEN)
    integer(c_int)    :: rc
    errflg = 0
    errmsg = ''
    c_errmsg(1) = c_null_char
    rc = ccpp_framework_finalize(c_errmsg, int(ERRMSG_LEN, c_int))
    if (rc /= 0) then
      errflg = int(rc)
      call c_to_f_string(c_errmsg, errmsg)
      if (len_trim(errmsg) == 0) errmsg = 'ccpp_framework_finalize returned error'
    end if
  end subroutine ccpp_final

end module scm_ccpp_cap
