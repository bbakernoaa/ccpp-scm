#
# CCPP SCM source code
#

SET(scm_source_files scm.F90
            scm_input.F90
            #scm_utils.F90
            scm_vgrid.F90
            scm_setup.F90
            #scm_forcing.F90
            #scm_time_integration.F90
            scm_output.F90
)

add_executable(scm ${scm_source_files})

if(CCPP_CPP_FRAMEWORK)
  # Link against the C++ framework libraries and the physics-only library.
  # Link order matters: scm-physics contains the Fortran shim symbols that
  # ccpp_generated_factory references, so scm-physics must come AFTER
  # ccpp_generated_factory in the link line (or we use --whole-archive).
  # Using whole-archive on the factory to preserve static initializers,
  # and placing scm-physics last to resolve its symbols.
  target_link_libraries(scm ccpp_core)
  if(TARGET ccpp_generated_factory)
    target_link_libraries(scm
        -Wl,--whole-archive
        $<TARGET_FILE:ccpp_generated_factory>
        -Wl,--no-whole-archive)
    target_link_libraries(scm ccpp_generated_factory)
  endif()
  target_link_libraries(scm scm-physics)
else()
  # Link against the legacy capgen-generated library (includes physics + caps)
  target_link_libraries(scm scm-ccpp)
endif()

if(OPENMP)
  target_link_libraries(scm OpenMP::OpenMP_Fortran)
endif()
target_link_libraries(scm NetCDF::NetCDF_Fortran)

add_custom_command(
        TARGET scm POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E create_symlink
                ${CMAKE_CURRENT_SOURCE_DIR}/run_scm.py
                ${CMAKE_BINARY_DIR}/run_scm.py)
