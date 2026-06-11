/** PM2: npm run daemon */
module.exports = {
  apps: [
    {
      name: 'ama-messenger',
      cwd: './server',
      script: 'dist/index.js',
      instances: 1,
      autorestart: true,
      watch: false,
      max_restarts: 50,
      min_uptime: '10s',
      restart_delay: 3000,
      exp_backoff_restart_delay: 1000,
      env: {
        NODE_ENV: 'production',
      },
    },
  ],
};
