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
  # ccpp_core must be linked with whole-archive to preserve self-registering
  # static initializers (suite factories) that have no explicit callers but
  # register themselves via side effects during static initialization.
  target_link_libraries(scm scm-physics
      -Wl,--whole-archive $<TARGET_FILE:ccpp_core> -Wl,--no-whole-archive)
  # Also need standard library linkage for C++ (pulled by ccpp_core)
  target_link_libraries(scm ccpp_core)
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
