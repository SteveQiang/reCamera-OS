################################################################################
#
# sscma-supervisor
#
################################################################################

SSCMA_SUPERVISOR_VERSION = 0.4.1
SSCMA_SUPERVISOR_SITE = /work/local-src
SSCMA_SUPERVISOR_SITE_METHOD = local
SSCMA_SUPERVISOR_LICENSE = Apache-2.0
SSCMA_SUPERVISOR_DEPENDENCIES = libhv mosquitto

# Configure step: prepare the build environment and run CMake to configure the build
define SSCMA_SUPERVISOR_CONFIGURE_CMDS
	mkdir -p $(@D)/solutions/supervisor/build && \
	cd $(@D)/solutions/supervisor/build && \
	$(BR2_CMAKE) -DSG200X_SDK_PATH=$(shell realpath $(BUILD_DIR)/../../../../) -DWEB=ON -DSYSROOT=${STAGING_DIR} -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$(TARGET_DIR) ..
endef

# Build step: compile the package using the Makefile in the build directory
define SSCMA_SUPERVISOR_BUILD_CMDS
    $(MAKE) -C $(@D)/solutions/supervisor/build
endef

# Install step: copy the built files to the target directory
define SSCMA_SUPERVISOR_INSTALL_TARGET_CMDS
	# Install the executable file
	$(INSTALL) -D -m 0755 $(@D)/solutions/supervisor/build/supervisor $(TARGET_DIR)/usr/local/bin/supervisor

	# Copy other files from the source directory to the target directory
	cp -r $(@D)/solutions/supervisor/rootfs/* $(TARGET_DIR)/
	# Buildroot may reuse an existing target file and retain its old mode during
	# incremental builds.  These scripts must always be executable in the image.
	chmod 0755 $(TARGET_DIR)/etc/init.d/S02studio-factory \
		$(TARGET_DIR)/etc/init.d/S93sscma-supervisor

endef

$(eval $(generic-package))
